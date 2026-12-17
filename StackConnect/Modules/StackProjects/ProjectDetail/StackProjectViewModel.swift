import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol StackProjectViewModelProtocol: ObservableObject {
    var uiState: StackProjectUiState { get set }
    func load() async
    /// Collapses or expands a store section (this screen only).
    func setGroup(_ id: String, expanded: Bool)
    /// Where a tap on `item` goes: its normal screen, as from its account.
    func route(for item: StackProjectResolvedItem) -> HomeRoute?
    /// Leading swipe / context menu. "Favorite" pins the item to this
    /// project's Favorites; "Unfavorite" unpins it and, when its own list
    /// favorites it (App Store / Google Play apps, repositories), clears that
    /// too, so it leaves the section. Persisted right away.
    func toggleFavorite(_ item: StackProjectResolvedItem) async
    /// Trailing swipe "Remove": unlinks the item from this project (it stays
    /// in its account). Persisted right away.
    func remove(_ item: StackProjectResolvedItem) async
    /// "Link Items" from the empty project: the picker over the project's
    /// items. Its Done saves the selection to the project.
    func makePickerViewModel() -> StackProjectItemPickerViewModel
    func requestDelete()
    func cancelDelete()
    /// Deletes the project. Returns whether it was deleted.
    func confirmDelete() async -> Bool
}

// MARK: - UiState

struct StackProjectUiState {
    let projectId: UUID
    var project: StackProject?
    /// The favorite items that resolve, on top, in the sections' order
    /// (store, then name): pinned in this project, or favorites of their own
    /// list (`listFavorites`). Not repeated in `groups`.
    var favorites: [StackProjectResolvedItem] = []
    /// The items favorited in their own list (App Store / Google Play app
    /// list, repository list): in Favorites too.
    var listFavorites: Set<StackProjectItem> = []
    /// The other items that resolve, one section per store (Code for the hosts).
    var groups: [StackProjectItemGroup] = []
    /// The collapsed sections (`StackProjectItemGroup.id`).
    var collapsedGroupIds: Set<String> = []
    var hasLoaded = false
    var isConfirmingDelete = false
    var toastMessage: ToastMessage?

    var title: String { project?.name ?? "" }

    /// Shown under the name; `nil` when the project has none.
    var projectDescription: String? { StackProject.normalizedDescription(project?.description) }

    /// The project is gone (deleted here or elsewhere).
    var isMissing: Bool { hasLoaded && project == nil }

    /// No item to show: the "Link Items" prompt.
    var showsEmptyState: Bool { hasLoaded && project != nil && groups.isEmpty && favorites.isEmpty }

    /// Every item shown, favorites first.
    var itemCount: Int { favorites.count + groups.reduce(0) { $0 + $1.items.count } }

    func isFavorite(_ item: StackProjectResolvedItem) -> Bool {
        isPinned(item) || listFavorites.contains(item.item)
    }

    /// Pinned to this project's Favorites (`StackProject.favoriteItems`).
    func isPinned(_ item: StackProjectResolvedItem) -> Bool {
        project?.isFavorite(item.item) ?? false
    }

    func isExpanded(_ group: StackProjectItemGroup) -> Bool {
        !collapsedGroupIds.contains(group.id)
    }

    /// The collapse key of the Favorites section (never a store's id).
    static let favoritesSectionId = "favorites"

    var isFavoritesExpanded: Bool { !collapsedGroupIds.contains(Self.favoritesSectionId) }

    var deleteConfirmation: StackConfirmation? {
        guard isConfirmingDelete, let project else { return nil }
        return StackConfirmation(
            title: String(localized: "Delete “\(project.name)”?", comment: "Projects: title of the confirmation before deleting a project. The placeholder is its name."),
            message: String(localized: "The project is deleted from this device. The apps, Firebase projects and repositories it links stay in their accounts.",
                            comment: "Projects: message of the confirmation before deleting a project."),
            confirmTitle: String(localized: "Delete Project", comment: "Projects: confirms deleting a project."),
            isDestructive: true,
            confirmIdentifier: "project.confirmDelete"
        )
    }
}

// MARK: - Implementation

/// One project: its items grouped by store, like the accounts lists group
/// accounts. Items whose account is gone are hidden, and their links are
/// removed from storage on load (the account deletion cascade removes them
/// too; this catches anything it missed).
@MainActor
final class StackProjectViewModel: StackProjectViewModelProtocol {

    @Published var uiState: StackProjectUiState

    private let store: StackProjectStoring
    private let inventoryLoader: StackProjectInventoryLoading
    private let firebaseLoader: StackProjectFirebaseLoading
    private let listFavorites: StackProjectListFavoritesWriting
    private let analytics: AnalyticsTracking
    private let notificationCenter: NotificationCenter
    /// The last inventory read, to regroup after a local change.
    private var inventory = StackProjectInventory()
    private var cancellables = Set<AnyCancellable>()
    /// A change notification arrived while the deletion was being confirmed:
    /// reload once the confirmation closes.
    private var hasDeferredReload = false

    init(
        projectId: UUID,
        store: StackProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        inventory: StackProjectInventoryLoading? = nil,
        firebaseLoader: StackProjectFirebaseLoading? = nil,
        listFavorites: StackProjectListFavoritesWriting? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = StackProjectUiState(projectId: projectId)
        self.listFavorites = listFavorites ?? StackProjectListFavoritesWriter(storage: storage)
        self.store = store ?? StackProjectStore.store(for: storage, notificationCenter: notificationCenter)
        self.inventoryLoader = inventory ?? StackProjectInventoryLoader(storage: storage)
        self.firebaseLoader = firebaseLoader ?? LiveStackProjectFirebaseLoader(storage: storage)
        self.analytics = analytics
        self.notificationCenter = notificationCenter

        Publishers.Merge(
            notificationCenter.publisher(for: .stackProjectsDidChange),
            notificationCenter.publisher(for: .accountsDidChange)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            Task { await self?.reloadAfterChange() }
        }
        .store(in: &cancellables)
    }

    func load() async {
        do {
            let project = try await store.project(id: uiState.projectId)
            let inventory = await inventoryLoader.load()
            self.inventory = inventory
            show(project)
            if !uiState.hasLoaded { uiState.hasLoaded = true }
            if let project {
                await removeDanglingItems(of: project, inventory: inventory)
            }
        } catch {
            Log.print.error("[Projects] Failed to load a project: \(error.localizedDescription, privacy: .public)")
            uiState.hasLoaded = true
        }
    }

    func setGroup(_ id: String, expanded: Bool) {
        if expanded {
            uiState.collapsedGroupIds.remove(id)
        } else {
            uiState.collapsedGroupIds.insert(id)
        }
    }

    func route(for item: StackProjectResolvedItem) -> HomeRoute? {
        item.route
    }

    func toggleFavorite(_ item: StackProjectResolvedItem) async {
        let isFavorite = !uiState.isFavorite(item)
        analytics.track(.buttonTap(isFavorite ? .favorite : .unfavorite, on: .projectDetail))
        var succeeded = true
        if isFavorite || uiState.isPinned(item) {
            succeeded = await write { store, id in
                try await store.setFavorite(item.item, isFavorite: isFavorite, inProject: id)
            }
        }
        if succeeded, !isFavorite, uiState.listFavorites.contains(item.item) {
            succeeded = await clearListFavorite(of: item)
        }
        // As the app and repository lists track their Favorite swipe.
        analytics.track(.action(.toggleFavorite, on: .projectDetail, result: succeeded ? .success : .failure,
                                parameters: [AnalyticsParameterKey.enabled: .bool(isFavorite)]))
    }

    /// Unfavorites `item` in its own list, then regroups (the list's flag is
    /// read with the inventory). A failure shows a toast.
    private func clearListFavorite(of item: StackProjectResolvedItem) async -> Bool {
        var succeeded = true
        do {
            try await listFavorites.clearListFavorite(of: item.item, in: inventory)
        } catch {
            Log.print.error("[Projects] Failed to unfavorite an item in its list: \(error.localizedDescription, privacy: .public)")
            uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
            succeeded = false
        }
        inventory = await inventoryLoader.load()
        show(uiState.project)
        return succeeded
    }

    func remove(_ item: StackProjectResolvedItem) async {
        analytics.track(.buttonTap(.remove, on: .projectDetail))
        await write { store, id in
            try await store.removeItem(item.item, fromProject: id)
        }
    }

    func makePickerViewModel() -> StackProjectItemPickerViewModel {
        StackProjectItemPickerViewModel(
            selection: uiState.project?.knownItems ?? [],
            inventory: inventoryLoader,
            firebaseLoader: firebaseLoader,
            analytics: analytics,
            notificationCenter: notificationCenter
        ) { [weak self] items in
            Task { await self?.linkItems(items) }
        }
    }

    /// The picker's Done: the selection becomes the project's items.
    func linkItems(_ items: [StackProjectItem]) async {
        await write { store, id in
            try await store.updateItems(id: id, items: items)
        }
        // A Firebase list the picker loaded live is recorded by now.
        inventory = await inventoryLoader.load()
        show(uiState.project)
    }

    func requestDelete() {
        uiState.isConfirmingDelete = true
    }

    func cancelDelete() {
        guard uiState.isConfirmingDelete else { return }
        uiState.isConfirmingDelete = false
        runDeferredReload()
    }

    /// A project or account changed elsewhere. Held while the deletion is
    /// being confirmed, so the screen under the confirmation doesn't change.
    func reloadAfterChange() async {
        guard !uiState.isConfirmingDelete else {
            hasDeferredReload = true
            return
        }
        await load()
    }

    private func runDeferredReload() {
        guard hasDeferredReload else { return }
        hasDeferredReload = false
        Task { await load() }
    }

    func confirmDelete() async -> Bool {
        uiState.isConfirmingDelete = false
        // Deleted: the screen closes, nothing to reload.
        hasDeferredReload = false
        let count = [AnalyticsParameterKey.count: AnalyticsValue.string(
            AnalyticsCountBucket(count: uiState.itemCount).rawValue
        )]
        do {
            try await store.delete(id: uiState.projectId)
            uiState.project = nil
            uiState.favorites = []
            uiState.listFavorites = []
            uiState.groups = []
            analytics.track(.action(.deleteProject, on: .projectDetail, result: .success, parameters: count))
            return true
        } catch {
            Log.print.error("[Projects] Failed to delete a project: \(error.localizedDescription, privacy: .public)")
            uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.deleteProject, on: .projectDetail, result: .failure, parameters: count))
            return false
        }
    }

    /// Runs one store write and shows the saved project at once (the change
    /// notification reloads it again). A failure shows a toast. Returns
    /// whether it was saved.
    @discardableResult
    private func write(_ operation: (StackProjectStoring, UUID) async throws -> StackProject) async -> Bool {
        do {
            let saved = try await operation(store, uiState.projectId)
            show(saved)
            return true
        } catch {
            Log.print.error("[Projects] Failed to update a project: \(error.localizedDescription, privacy: .public)")
            uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
            return false
        }
    }

    /// Splits the project's resolved items into Favorites and store sections.
    /// Only the parts that changed are written: every write to `uiState`
    /// re-renders the screen (and its toolbar menu with the confirmation).
    private func show(_ project: StackProject?) {
        let resolved = (project?.items ?? []).compactMap(inventory.resolve)
        let listFavorites = Set(resolved.map(\.item).filter(inventory.isFavoriteInItsList))
        let favoriteItems = resolved.filter { (project?.isFavorite($0.item) ?? false) || listFavorites.contains($0.item) }
        let favoriteSet = Set(favoriteItems.map(\.item))
        let favorites = StackProjectGrouping.groups(of: favoriteItems).flatMap(\.items)
        let groups = StackProjectGrouping.groups(of: resolved.filter { !favoriteSet.contains($0.item) })
        if uiState.project != project { uiState.project = project }
        if uiState.listFavorites != listFavorites { uiState.listFavorites = listFavorites }
        if uiState.favorites != favorites { uiState.favorites = favorites }
        if uiState.groups != groups { uiState.groups = groups }
    }

    /// Links to accounts that are gone, removed from storage. Only when the
    /// accounts were read: a failed read says nothing about them.
    private func removeDanglingItems(of project: StackProject, inventory: StackProjectInventory) async {
        guard inventory.hasReadAccounts else { return }
        let accountIds = inventory.accountIds
        let hasDangling = project.items.contains { item in
            guard let accountId = item.accountId else { return false }
            return !accountIds.contains(accountId)
        }
        guard hasDangling else { return }
        do {
            try await store.removeItems(keepingAccounts: accountIds)
        } catch {
            Log.print.error("[Projects] Failed to remove dangling items: \(error.localizedDescription, privacy: .public)")
        }
    }
}
