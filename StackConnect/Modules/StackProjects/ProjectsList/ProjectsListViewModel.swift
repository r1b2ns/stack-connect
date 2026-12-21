import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol ProjectsListViewModelProtocol: ObservableObject {
    var uiState: ProjectsListUiState { get set }
    /// The projects, their groups and the Accounts card's summary. Run by
    /// the view's `.task`, so again when coming back from the accounts list.
    func load() async
    /// The Accounts card's summary (total, needing attention, per store).
    func loadAccountsSummary() async
    /// Swipe to delete: asks for a confirmation first.
    func requestDelete(_ row: ProjectsListRow)
    /// The confirmation's "Delete Project". Takes the row the confirmation
    /// presented: SwiftUI resets the alert's binding (`cancelDelete()`)
    /// before the button's action runs, so `pendingDelete` is already gone.
    func confirmDelete(_ row: ProjectsListRow) async
    /// The confirmation closed (Cancel, or SwiftUI resetting its binding).
    func cancelDelete()
    func clearSearch()
    /// A project row's Move or Delete was used (swipe, press-and-hold menu
    /// or VoiceOver): the row actions tip goes away for good.
    func rowActionUsed()

    // MARK: Groups

    /// "New Group" (toolbar) or "New Group…" (moving `row`): creates the
    /// group, then moves `row` into it. A blank name changes nothing.
    func createGroup(named name: String, moving row: ProjectsListRow?) async
    /// A group header's "Rename…". A blank name changes nothing.
    func renameGroup(_ group: StackProjectGroup, to name: String) async
    /// A group header's "Delete Group": asks for a confirmation first.
    func requestDeleteGroup(_ group: StackProjectGroup)
    /// The confirmation's "Delete Group" (receives the group it presented,
    /// as `confirmDelete(_:)`). Its projects become ungrouped.
    func confirmDeleteGroup(_ group: StackProjectGroup) async
    /// The group confirmation closed.
    func cancelDeleteGroup()
    /// Moves a project into a group (`nil`: No Group).
    func moveProject(_ row: ProjectsListRow, toGroup groupId: UUID?) async
    /// The reorder sheet's "Done": the groups in their new order.
    func moveGroups(orderedIds: [UUID]) async
    /// The "Move to Group" sheet's view model for `row`, on this list's store
    /// and groups.
    func makeMoveToGroupViewModel(for row: ProjectsListRow) -> ProjectMoveToGroupViewModel
    /// An empty group's "Move Existing Project…" sheet's view model: the
    /// projects outside `group`, on this list's store.
    func makeMoveIntoGroupViewModel(for group: StackProjectGroup) -> ProjectMoveIntoGroupViewModel

    // MARK: Intro

    /// The first visit of the list (once per install): presents the intro
    /// sheet. Run by the view's `.task` after `load()`, so the last page
    /// knows whether projects exist.
    func presentIntroIfNeeded()
    /// A page dot: moves to `page`.
    func showIntroPage(_ page: Int)
    /// The prominent button: "Continue" moves to the next page; on the last
    /// page "Create First Project" (no project yet) closes the sheet and
    /// starts the create flow, "Get Started" just closes it.
    func introPrimaryAction()
    /// "Skip": closes the sheet.
    func skipIntro()
    /// The sheet's binding was reset (swipe down).
    func closeIntro()
    /// The sheet is gone, however it was closed: marks the intro seen and
    /// says whether to start the create flow now.
    func introDidDismiss() -> ProjectsIntroOutcome
}

// MARK: - Intro state

/// The projects intro sheet (option B of the prototype): four pages, each
/// an animation, a title and a message.
struct ProjectsIntroState: Equatable {
    static let pageCount = 4
    static let lastPage = pageCount - 1

    var isPresented = false
    /// The page on screen, `0..<pageCount`.
    var page = 0
    /// "Create First Project" closed the sheet: the create flow starts once
    /// it is gone.
    var startsCreateProject = false

    var isLastPage: Bool { page >= Self.lastPage }
}

/// The prominent button of the intro sheet.
enum ProjectsIntroPrimaryButton: Equatable {
    /// Pages 1 and 2: the next page.
    case `continue`
    /// The last page, no project yet: the create flow.
    case createFirstProject
    /// The last page, projects exist: closes the sheet.
    case getStarted
}

/// What follows the intro sheet's dismissal.
enum ProjectsIntroOutcome: Equatable {
    case none
    /// "Create First Project": present the project editor (the empty
    /// state's "Create Project").
    case createProject
}

// MARK: - UiState

/// One store (or Code) and how many of a project's items it holds.
struct ProjectsListGroupCount: Hashable, Identifiable {
    let kind: AccountProviderGroup.Kind
    let count: Int

    var id: String { kind.id }
}

/// A project in the list.
struct ProjectsListRow: Identifiable, Hashable {
    let id: UUID
    let name: String
    /// The items that resolve (their account is still stored).
    let itemCount: Int
    /// Per store, in the project screen's section order.
    let groups: [ProjectsListGroupCount]
    /// The project's color; `nil` keeps the default Projects tint.
    var color: StackProjectColor? = nil
    /// The project's group (user-made section), `nil` when ungrouped or when
    /// its group no longer exists.
    var groupId: UUID? = nil
    /// The project's tile (color and icon, fallbacks applied).
    var tile: StackProjectTile = .default
}

/// What an empty group's "Add Project" offers.
enum ProjectsListAddToGroupOptions: Equatable {
    /// No project elsewhere: the button starts the create flow at once.
    case newProject
    /// Projects exist in other groups (or in none): a menu with "New
    /// Project" and "Move Existing Project…".
    case newOrMoveExisting
}

/// A section of the projects list: one per group, in the groups' order,
/// then the projects in no group.
struct ProjectsListSection: Identifiable, Hashable {
    let id: String
    /// `nil` for the No Group section.
    let groupId: UUID?
    /// The group's name, "No Group", or `nil` (no header) when there are no
    /// groups at all.
    let title: String?
    let rows: [ProjectsListRow]

    static let ungroupedId = "projects.ungrouped"
}

struct ProjectsListUiState {
    /// The list is the Projects tab's root: no
    /// Accounts card, the Home shows it. `false`: the list pushed from the
    /// Home or in the split view.
    var isTabRoot = false
    /// The Accounts card at the top of the list (Summary style, as in
    /// Settings): opens the unified accounts list.
    var accountsSummary: AccountsSummary = .empty
    var rows: [ProjectsListRow] = []
    var hasLoaded = false
    var query = ""
    /// The project whose deletion is being confirmed.
    var pendingDelete: ProjectsListRow?
    var toastMessage: ToastMessage?
    /// The user-made groups (sections), in their order.
    var projectGroups: [StackProjectGroup] = []
    /// The group whose deletion is being confirmed.
    var pendingGroupDelete: StackProjectGroup?
    /// The intro sheet shown on the first visit.
    var intro = ProjectsIntroState()

    /// The intro's prominent button: "Continue" before the last page, then
    /// "Create First Project" without any project, "Get Started" otherwise.
    var introPrimaryButton: ProjectsIntroPrimaryButton {
        guard intro.isLastPage else { return .continue }
        return rows.isEmpty ? .createFirstProject : .getStarted
    }

    /// `rows` narrowed to the search (name, case- and diacritic-insensitive).
    var visibleRows: [ProjectsListRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return rows }
        return rows.filter { $0.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The Accounts card above the projects (and above the "Create Project"
    /// empty state). Hidden while searching: the search narrows projects.
    /// Never as the Projects tab's root: the Home shows it then.
    var showsAccountsCard: Bool { hasLoaded && !isSearching && !isTabRoot }

    /// The tip about a row's Move and Delete (swipe, press and hold), above
    /// the projects: only with at least one project row, and not while
    /// searching. TipKit hides it once closed or invalidated.
    var showsRowActionsTip: Bool { hasLoaded && !rows.isEmpty && !isSearching }

    /// No project and no group yet: the "Create Project" empty state.
    var showsEmptyState: Bool { hasLoaded && rows.isEmpty && projectGroups.isEmpty }

    /// Projects (or groups) exist but no project matches the search.
    var showsNoResults: Bool { isSearching && visibleRows.isEmpty && !(rows.isEmpty && projectGroups.isEmpty) }

    /// `visibleRows` by group: every group in order (an empty one too, unless
    /// searching), then No Group last and only when it has rows. Without any
    /// group, one section without a header (the plain list).
    var sections: [ProjectsListSection] {
        let visible = visibleRows
        let knownIds = Set(projectGroups.map(\.id))
        var sections: [ProjectsListSection] = projectGroups.compactMap { group in
            let rows = visible.filter { $0.groupId == group.id }
            if rows.isEmpty && isSearching { return nil }
            return ProjectsListSection(id: group.id.uuidString, groupId: group.id, title: group.name, rows: rows)
        }
        let ungrouped = visible.filter { row in row.groupId.map { !knownIds.contains($0) } ?? true }
        if !ungrouped.isEmpty {
            sections.append(ProjectsListSection(
                id: ProjectsListSection.ungroupedId,
                groupId: nil,
                title: projectGroups.isEmpty ? nil : StackProjectGroupCopy.noGroup,
                rows: ungrouped
            ))
        }
        return sections
    }

    /// An empty group's "Add Project": a menu when some project could move
    /// into `groupId` (every project counts, the search aside), else straight
    /// to a new project.
    func addToGroupOptions(for groupId: UUID) -> ProjectsListAddToGroupOptions {
        rows.contains { $0.groupId != groupId } ? .newOrMoveExisting : .newProject
    }

    /// The confirmation asked before deleting `group`.
    static func deleteGroupConfirmation(for group: StackProjectGroup) -> StackConfirmation {
        StackConfirmation(
            title: StackProjectGroupCopy.deleteTitle(group.name),
            message: StackProjectGroupCopy.deleteMessage,
            confirmTitle: StackProjectGroupCopy.deleteGroup,
            isDestructive: true,
            confirmIdentifier: "projects.group.confirmDelete"
        )
    }

    var deleteConfirmation: StackConfirmation? {
        pendingDelete.map(Self.deleteConfirmation(for:))
    }

    /// The confirmation asked before deleting `row`.
    static func deleteConfirmation(for row: ProjectsListRow) -> StackConfirmation {
        StackConfirmation(
            title: String(localized: "Delete “\(row.name)”?", comment: "Projects: title of the confirmation before deleting a project. The placeholder is its name."),
            message: String(localized: "The project is deleted from this device. The apps, Firebase projects and repositories it links stay in their accounts.",
                            comment: "Projects: message of the confirmation before deleting a project."),
            confirmTitle: String(localized: "Delete Project", comment: "Projects: confirms deleting a project."),
            isDestructive: true,
            confirmIdentifier: "projects.confirmDelete"
        )
    }
}

// MARK: - Implementation

@MainActor
final class ProjectsListViewModel: ProjectsListViewModelProtocol {

    @Published var uiState = ProjectsListUiState()

    private let store: StackProjectStoring
    private let inventory: StackProjectInventoryLoading
    private let analytics: AnalyticsTracking
    private let storage: PersistentStorable
    private let statusProvider: AccountStatusProviding
    private let introStore: ProjectsIntroStoring
    private let rowActionsTip: ProjectsRowActionsTipRecording
    /// The row actions tip was already told about a used action: once per
    /// list is enough.
    private var didRecordRowAction = false
    private var cancellables = Set<AnyCancellable>()
    /// The intro was considered for this list: later `.task` runs (coming
    /// back from a project) don't present it again.
    private var didEvaluateIntro = false
    /// A change notification arrived while a deletion was being confirmed:
    /// reload once the confirmation closes.
    private var hasDeferredReload = false
    /// Bumped by a deletion: a load started before it (the deferred reload
    /// `cancelDelete()` runs as the alert closes) must not bring the deleted
    /// row back.
    private var rowsGeneration = 0

    init(
        store: StackProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        inventory: StackProjectInventoryLoading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        keychain: KeyStorable = KeychainStorable.shared,
        statusProvider: AccountStatusProviding? = nil,
        notificationCenter: NotificationCenter = .default,
        introStore: ProjectsIntroStoring? = nil,
        rowActionsTip: ProjectsRowActionsTipRecording? = nil,
        isTabRoot: Bool = false
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.introStore = introStore ?? ProjectsIntroStoreFactory.make()
        self.rowActionsTip = rowActionsTip ?? ProjectsRowActionsTipRecorder()
        self.store = store ?? StackProjectStore.store(for: storage, notificationCenter: notificationCenter)
        self.inventory = inventory ?? StackProjectInventoryLoader(storage: storage)
        self.analytics = analytics
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        uiState.isTabRoot = isTabRoot

        // An account's status changed (sign-in expired, sync finished): the
        // Accounts card's "need attention" follows. Account additions and
        // deletions reload everything below.
        self.statusProvider.changes
            .sink { [weak self] in
                Task { await self?.loadAccountsSummary() }
            }
            .store(in: &cancellables)

        // A project created, edited or deleted elsewhere, or an account
        // (and its items) deleted.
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
        await loadAccountsSummary()
        let generation = rowsGeneration
        do {
            let projects = try await store.projects()
            let groups = try await store.groups()
            let inventory = await inventory.load()
            // A deletion finished meanwhile: these rows predate it.
            guard generation == rowsGeneration else { return }
            let groupIds = Set(groups.map(\.id))
            let rows = projects.map { Self.row(for: $0, inventory: inventory, groupIds: groupIds) }
            // Every write to `uiState` re-renders the list: only publish rows
            // (and groups) that actually changed.
            if groups != uiState.projectGroups {
                uiState.projectGroups = groups
            }
            if rows != uiState.rows {
                uiState.rows = rows
            }
            // The group being confirmed was deleted elsewhere.
            if let pending = uiState.pendingGroupDelete, !groupIds.contains(pending.id) {
                uiState.pendingGroupDelete = nil
            }
            // The project being confirmed was deleted elsewhere.
            if let pending = uiState.pendingDelete, !rows.contains(where: { $0.id == pending.id }) {
                uiState.pendingDelete = nil
            }
        } catch {
            Log.print.error("[Projects] Failed to load projects: \(error.localizedDescription, privacy: .public)")
        }
        if !uiState.hasLoaded {
            uiState.hasLoaded = true
        }
    }

    func loadAccountsSummary() async {
        do {
            let accounts: [AccountModel] = try await storage.fetchAll(AccountModel.self)
            let summary = AccountsSummary(accounts: accounts, statuses: statusProvider.statuses(for: accounts))
            // Every write to `uiState` re-renders the list.
            if summary != uiState.accountsSummary {
                uiState.accountsSummary = summary
            }
        } catch {
            Log.print.error("[Projects] Failed to load the accounts summary: \(error.localizedDescription, privacy: .public)")
        }
    }

    func requestDelete(_ row: ProjectsListRow) {
        uiState.pendingDelete = row
    }

    func cancelDelete() {
        guard uiState.pendingDelete != nil else { return }
        uiState.pendingDelete = nil
        runDeferredReload()
    }

    func confirmDelete(_ row: ProjectsListRow) async {
        if uiState.pendingDelete != nil {
            uiState.pendingDelete = nil
        }
        defer { runDeferredReload() }
        let count = [AnalyticsParameterKey.count: AnalyticsValue.string(AnalyticsCountBucket(count: row.itemCount).rawValue)]
        do {
            try await store.delete(id: row.id)
            rowsGeneration += 1
            uiState.rows.removeAll { $0.id == row.id }
            analytics.track(.action(.deleteProject, on: .projects, result: .success, parameters: count))
        } catch {
            Log.print.error("[Projects] Failed to delete a project: \(error.localizedDescription, privacy: .public)")
            uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.deleteProject, on: .projects, result: .failure, parameters: count))
        }
    }

    /// A project or account changed elsewhere. Held while a deletion is being
    /// confirmed, so the list under the confirmation doesn't change.
    func reloadAfterChange() async {
        guard uiState.pendingDelete == nil, uiState.pendingGroupDelete == nil else {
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

    func clearSearch() {
        uiState.query = ""
    }

    func rowActionUsed() {
        guard !didRecordRowAction else { return }
        didRecordRowAction = true
        rowActionsTip.rowActionUsed()
    }

    /// `groupIds`: the groups that exist; a project pointing at another one
    /// is ungrouped. `nil` keeps the project's group as stored.
    static func row(for project: StackProject, inventory: StackProjectInventory, groupIds: Set<UUID>? = nil) -> ProjectsListRow {
        let resolved = project.items.compactMap(inventory.resolve)
        let groupId = project.groupId.flatMap { id in (groupIds?.contains(id) ?? true) ? id : nil }
        return ProjectsListRow(
            id: project.id,
            name: project.name,
            itemCount: resolved.count,
            groups: StackProjectGrouping.counts(of: resolved).map { ProjectsListGroupCount(kind: $0.kind, count: $0.count) },
            color: project.color,
            groupId: groupId,
            tile: StackProjectTile(project: project, inventory: inventory)
        )
    }

    // MARK: - Groups

    func createGroup(named name: String, moving row: ProjectsListRow?) async {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            let group = try await store.createGroup(name: name)
            if let row {
                try await store.moveProject(id: row.id, toGroup: group.id)
            }
            await load()
        } catch {
            showGroupError(error, action: "create a group")
        }
    }

    func renameGroup(_ group: StackProjectGroup, to name: String) async {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try await store.renameGroup(id: group.id, name: name)
            await load()
        } catch {
            showGroupError(error, action: "rename a group")
        }
    }

    func requestDeleteGroup(_ group: StackProjectGroup) {
        uiState.pendingGroupDelete = group
    }

    func cancelDeleteGroup() {
        guard uiState.pendingGroupDelete != nil else { return }
        uiState.pendingGroupDelete = nil
        runDeferredReload()
    }

    func confirmDeleteGroup(_ group: StackProjectGroup) async {
        if uiState.pendingGroupDelete != nil {
            uiState.pendingGroupDelete = nil
        }
        defer { runDeferredReload() }
        do {
            try await store.deleteGroup(id: group.id)
            // A load started before the deletion must not bring the group back.
            rowsGeneration += 1
            uiState.projectGroups.removeAll { $0.id == group.id }
            for index in uiState.rows.indices where uiState.rows[index].groupId == group.id {
                uiState.rows[index].groupId = nil
            }
        } catch {
            showGroupError(error, action: "delete a group")
        }
    }

    func moveProject(_ row: ProjectsListRow, toGroup groupId: UUID?) async {
        guard row.groupId != groupId else { return }
        do {
            try await store.moveProject(id: row.id, toGroup: groupId)
            await load()
        } catch {
            showGroupError(error, action: "move a project")
        }
    }

    func moveGroups(orderedIds: [UUID]) async {
        guard orderedIds != uiState.projectGroups.map(\.id) else { return }
        do {
            try await store.moveGroups(orderedIds: orderedIds)
            await load()
        } catch {
            showGroupError(error, action: "reorder the groups")
        }
    }

    func makeMoveToGroupViewModel(for row: ProjectsListRow) -> ProjectMoveToGroupViewModel {
        ProjectMoveToGroupViewModel(row: row, groups: uiState.projectGroups, store: store)
    }

    func makeMoveIntoGroupViewModel(for group: StackProjectGroup) -> ProjectMoveIntoGroupViewModel {
        ProjectMoveIntoGroupViewModel(group: group, rows: uiState.rows, groups: uiState.projectGroups, store: store)
    }

    // MARK: - Intro

    func presentIntroIfNeeded() {
        guard !didEvaluateIntro else { return }
        didEvaluateIntro = true
        guard !introStore.hasSeen else { return }
        Log.print.info("[Projects] Presenting the projects intro")
        uiState.intro = ProjectsIntroState(isPresented: true)
    }

    func showIntroPage(_ page: Int) {
        let target = min(max(page, 0), ProjectsIntroState.lastPage)
        guard target != uiState.intro.page else { return }
        uiState.intro.page = target
    }

    func introPrimaryAction() {
        switch uiState.introPrimaryButton {
        case .continue:
            showIntroPage(uiState.intro.page + 1)
        case .createFirstProject:
            uiState.intro.startsCreateProject = true
            finishIntro()
        case .getStarted:
            finishIntro()
        }
    }

    func skipIntro() {
        finishIntro()
    }

    func closeIntro() {
        guard uiState.intro.isPresented else { return }
        uiState.intro.isPresented = false
    }

    func introDidDismiss() -> ProjectsIntroOutcome {
        introStore.markSeen()
        let startsCreate = uiState.intro.startsCreateProject
        uiState.intro.isPresented = false
        uiState.intro.startsCreateProject = false
        return startsCreate ? .createProject : .none
    }

    /// Skip or the last page's button: seen at once (the dismissal marks
    /// it again), then the sheet closes.
    private func finishIntro() {
        introStore.markSeen()
        uiState.intro.isPresented = false
    }

    private func showGroupError(_ error: Error, action: StaticString) {
        Log.print.error("[Projects] Failed to \(String(describing: action), privacy: .public): \(error.localizedDescription, privacy: .public)")
        uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
    }
}
