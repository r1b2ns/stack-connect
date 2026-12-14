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
    func requestDelete()
    func cancelDelete()
    /// Deletes the project. Returns whether it was deleted.
    func confirmDelete() async -> Bool
}

// MARK: - UiState

struct StackProjectUiState {
    let projectId: UUID
    var project: StackProject?
    /// The items that resolve, one section per store (Code for the hosts).
    var groups: [StackProjectItemGroup] = []
    /// The collapsed sections (`StackProjectItemGroup.id`).
    var collapsedGroupIds: Set<String> = []
    var hasLoaded = false
    var isConfirmingDelete = false
    var toastMessage: ToastMessage?

    var title: String { project?.name ?? "" }

    /// The project is gone (deleted here or elsewhere).
    var isMissing: Bool { hasLoaded && project == nil }

    /// No item to show: the "Link Items" prompt.
    var showsEmptyState: Bool { hasLoaded && project != nil && groups.isEmpty }

    func isExpanded(_ group: StackProjectItemGroup) -> Bool {
        !collapsedGroupIds.contains(group.id)
    }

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
    private let analytics: AnalyticsTracking
    private var cancellables = Set<AnyCancellable>()

    init(
        projectId: UUID,
        store: StackProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        inventory: StackProjectInventoryLoading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = StackProjectUiState(projectId: projectId)
        self.store = store ?? StackProjectStore.store(for: storage, notificationCenter: notificationCenter)
        self.inventoryLoader = inventory ?? StackProjectInventoryLoader(storage: storage)
        self.analytics = analytics

        Publishers.Merge(
            notificationCenter.publisher(for: .stackProjectsDidChange),
            notificationCenter.publisher(for: .accountsDidChange)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            Task { await self?.load() }
        }
        .store(in: &cancellables)
    }

    func load() async {
        do {
            let project = try await store.project(id: uiState.projectId)
            let inventory = await inventoryLoader.load()
            uiState.project = project
            uiState.groups = StackProjectGrouping.groups(of: (project?.items ?? []).compactMap(inventory.resolve))
            uiState.hasLoaded = true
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

    func requestDelete() {
        uiState.isConfirmingDelete = true
    }

    func cancelDelete() {
        uiState.isConfirmingDelete = false
    }

    func confirmDelete() async -> Bool {
        uiState.isConfirmingDelete = false
        let count = [AnalyticsParameterKey.count: AnalyticsValue.string(
            AnalyticsCountBucket(count: uiState.groups.reduce(0) { $0 + $1.items.count }).rawValue
        )]
        do {
            try await store.delete(id: uiState.projectId)
            uiState.project = nil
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
