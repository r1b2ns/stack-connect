import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol StackProjectEditorViewModelProtocol: ObservableObject {
    var uiState: StackProjectEditorUiState { get set }
    /// Reads the inventory to name the linked items. Called again when the
    /// picker closes: a Firebase list it loaded live is recorded by then.
    func load() async
    /// The picker's Done: its selection becomes the draft's (saved with Save).
    func setSelection(_ items: [StackProjectItem])
    /// The name field: capped to `StackProject.maxNameLength` (typing stops
    /// there, a paste is cut). A longer name saved before the cap is shown
    /// whole until it is edited.
    func setName(_ name: String)
    /// Swipe on a linked item: unlinks it.
    func remove(_ item: StackProjectItem)
    /// Creates or updates the project. Returns it when saved.
    func save() async -> StackProject?
    /// The "Link Items" picker over the current selection. Its changes reach
    /// the draft only through Done.
    func makePickerViewModel() -> StackProjectItemPickerViewModel
}

// MARK: - Mode

/// What the editor sheet does.
enum StackProjectEditorMode: Identifiable, Hashable {
    case create
    /// A new project that lands in the group `groupId` once saved (an empty
    /// group's "Add Project" on the projects list).
    case createInGroup(UUID)
    case edit(StackProject)

    var id: String {
        switch self {
        case .create: return "create"
        case .createInGroup(let groupId): return "create.\(groupId.uuidString)"
        case .edit(let project): return project.id.uuidString
        }
    }

    /// A new project (with or without a target group).
    var isCreate: Bool {
        if case .edit = self { return false }
        return true
    }
}

// MARK: - UiState

struct StackProjectEditorUiState {
    let mode: StackProjectEditorMode
    var name: String
    /// Optional; trimmed on save, `nil` when empty.
    var description: String = ""
    /// The linked items, in the order they were linked.
    var selection: [StackProjectItem]
    /// The selected items that resolve, grouped like the project screen.
    var groups: [StackProjectItemGroup] = []
    var isSaving = false
    var errorMessage: String?

    var isNew: Bool { mode.isCreate }

    var title: String {
        isNew
            ? String(localized: "New Project", comment: "Projects: title of the sheet that creates a project.")
            : String(localized: "Edit Project", comment: "Projects: title of the sheet that renames a project and changes its items.")
    }

    /// A name is required.
    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }

    var selectedCount: Int { groups.reduce(0) { $0 + $1.items.count } }
}

// MARK: - Implementation

@MainActor
final class StackProjectEditorViewModel: StackProjectEditorViewModelProtocol {

    @Published var uiState: StackProjectEditorUiState

    private let store: StackProjectStoring
    private let inventoryLoader: StackProjectInventoryLoading
    private let firebaseLoader: StackProjectFirebaseLoading
    private let analytics: AnalyticsTracking
    private var inventory = StackProjectInventory()

    init(
        mode: StackProjectEditorMode,
        store: StackProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        inventory: StackProjectInventoryLoading? = nil,
        firebaseLoader: StackProjectFirebaseLoading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        switch mode {
        case .create, .createInGroup:
            uiState = StackProjectEditorUiState(mode: mode, name: "", selection: [])
        case .edit(let project):
            uiState = StackProjectEditorUiState(mode: mode, name: project.name, description: project.description ?? "",
                                                selection: project.knownItems)
        }
        self.store = store ?? StackProjectStore.store(for: storage)
        self.inventoryLoader = inventory ?? StackProjectInventoryLoader(storage: storage)
        self.firebaseLoader = firebaseLoader ?? LiveStackProjectFirebaseLoader(storage: storage)
        self.analytics = analytics
    }

    func load() async {
        inventory = await inventoryLoader.load()
        regroup()
    }

    func setName(_ name: String) {
        uiState.name = StackProject.cappedName(name)
    }

    func setSelection(_ items: [StackProjectItem]) {
        uiState.selection = items
        regroup()
    }

    func remove(_ item: StackProjectItem) {
        uiState.selection.removeAll { $0 == item }
        regroup()
    }

    func save() async -> StackProject? {
        guard uiState.canSave else { return nil }
        uiState.isSaving = true
        uiState.errorMessage = nil
        defer { uiState.isSaving = false }
        let action: AnalyticsAction = uiState.isNew ? .createProject : .updateProject
        let count = [AnalyticsParameterKey.count: AnalyticsValue.string(AnalyticsCountBucket(count: uiState.selection.count).rawValue)]
        do {
            let saved: StackProject
            switch uiState.mode {
            case .create:
                saved = try await store.create(name: uiState.name, description: uiState.description, color: nil,
                                               items: uiState.selection)
            case .createInGroup(let groupId):
                let created = try await store.create(name: uiState.name, description: uiState.description, color: nil,
                                                     items: uiState.selection)
                saved = await moved(created, toGroup: groupId)
            case .edit(let project):
                saved = try await store.update(id: project.id, name: uiState.name, description: uiState.description,
                                               items: uiState.selection)
            }
            analytics.track(.action(action, on: .projectEditor, result: .success, parameters: count))
            return saved
        } catch {
            Log.print.error("[Projects] Failed to save a project: \(error.localizedDescription, privacy: .public)")
            uiState.errorMessage = Self.message(for: error)
            analytics.track(.action(action, on: .projectEditor, result: .failure, parameters: count))
            return nil
        }
    }

    func makePickerViewModel() -> StackProjectItemPickerViewModel {
        StackProjectItemPickerViewModel(
            selection: uiState.selection,
            inventory: inventoryLoader,
            firebaseLoader: firebaseLoader,
            analytics: analytics
        ) { [weak self] items in
            self?.setSelection(items)
        }
    }

    /// The new project moved into its target group. A failed move (the group
    /// was deleted meanwhile) keeps the project, ungrouped: it is saved.
    private func moved(_ project: StackProject, toGroup groupId: UUID) async -> StackProject {
        do {
            return try await store.moveProject(id: project.id, toGroup: groupId)
        } catch {
            Log.print.error("[Projects] Failed to move a new project into its group: \(error.localizedDescription, privacy: .public)")
            return project
        }
    }

    private func regroup() {
        uiState.groups = StackProjectGrouping.groups(of: uiState.selection.compactMap(inventory.resolve))
    }

    private static func message(for error: Error) -> String {
        switch error as? StackProjectStoreError {
        case .emptyName:
            return String(localized: "Enter a name for the project.", comment: "Projects: the project editor was saved without a name.")
        case .notFound:
            return String(localized: "This project was deleted.", comment: "Projects: the project being edited no longer exists.")
        case nil:
            return error.userFacingMessage
        }
    }
}
