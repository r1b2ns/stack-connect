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
    /// The "Project Icon" sheet over the current draft. Its OK hands the
    /// picked icon to the draft (saved with Save); Cancel changes nothing.
    func makeIconPickerViewModel(isCameraAvailable: Bool) -> StackProjectIconPickerViewModel
    /// The editor closes without saving: a photo picked meanwhile is dropped.
    func discardDraft()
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
    /// The color and icon being edited (saved with Save).
    var iconDraft = StackProjectIconDraft()
    /// The draft's tile, as the projects list will draw it.
    var tile: StackProjectTile = .default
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

    /// "Push" shows while editing a saved project (a new one has nothing
    /// set up yet).
    var showsPush: Bool { !isNew }

    /// What "Push" opens: the linked items that resolve (the draft's, so an
    /// item just linked is there too), by provider.
    var pushScope: ProjectPushSettingsScope {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectName: String
        if case .edit(let project) = mode, trimmed.isEmpty {
            projectName = project.name
        } else {
            projectName = trimmed
        }
        return ProjectPushSettingsScope(projectName: projectName, items: groups.flatMap { $0.items.map(\.item) })
    }
}

// MARK: - Implementation

@MainActor
final class StackProjectEditorViewModel: StackProjectEditorViewModelProtocol {

    @Published var uiState: StackProjectEditorUiState

    private let store: StackProjectStoring
    private let inventoryLoader: StackProjectInventoryLoading
    private let firebaseLoader: StackProjectFirebaseLoading
    private let analytics: AnalyticsTracking
    private let iconFiles: StackProjectIconFileStoring
    private let photoProcessor: StackProjectPhotoProcessing
    private var inventory = StackProjectInventory()

    init(
        mode: StackProjectEditorMode,
        store: StackProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        inventory: StackProjectInventoryLoading? = nil,
        firebaseLoader: StackProjectFirebaseLoading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        iconFiles: StackProjectIconFileStoring = StackProjectIconFileStore.shared,
        photoProcessor: StackProjectPhotoProcessing = StackProjectPhotoProcessor()
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        switch mode {
        case .create, .createInGroup:
            uiState = StackProjectEditorUiState(mode: mode, name: "", selection: [])
        case .edit(let project):
            var state = StackProjectEditorUiState(mode: mode, name: project.name, description: project.description ?? "",
                                                  selection: project.knownItems)
            state.iconDraft = StackProjectIconDraft(appearance: project.appearance)
            uiState = state
        }
        self.store = store ?? StackProjectStore.store(for: storage)
        self.inventoryLoader = inventory ?? StackProjectInventoryLoader(storage: storage)
        self.firebaseLoader = firebaseLoader ?? LiveStackProjectFirebaseLoader(storage: storage)
        self.analytics = analytics
        self.iconFiles = iconFiles
        self.photoProcessor = photoProcessor
        refreshTile()
    }

    func load() async {
        inventory = await inventoryLoader.load()
        regroup()
    }

    func setName(_ name: String) {
        uiState.name = StackProject.cappedName(name)
        refreshTile()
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
        // A photo picked in this session becomes a file of the store first;
        // it is deleted again if the project can't be saved.
        var committedPhoto: String?
        do {
            let appearance = try committedAppearance(&committedPhoto)
            let saved: StackProject
            switch uiState.mode {
            case .create:
                saved = try await store.create(name: uiState.name, description: uiState.description, appearance: appearance,
                                               items: uiState.selection)
            case .createInGroup(let groupId):
                let created = try await store.create(name: uiState.name, description: uiState.description, appearance: appearance,
                                                     items: uiState.selection)
                saved = await moved(created, toGroup: groupId)
            case .edit(let project):
                saved = try await store.update(id: project.id, name: uiState.name, description: uiState.description,
                                               items: uiState.selection, appearance: appearance)
            }
            if committedPhoto != nil, let staged = uiState.iconDraft.stagedPhoto {
                // The draft now points at the saved copy.
                iconFiles.discard(staged: staged)
                uiState.iconDraft = StackProjectIconDraft(appearance: appearance)
                refreshTile()
            }
            analytics.track(.action(action, on: .projectEditor, result: .success, parameters: count))
            return saved
        } catch {
            if let committedPhoto {
                // The draft keeps its staged photo for another Save.
                iconFiles.delete(fileName: committedPhoto)
            }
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

    func makeIconPickerViewModel(isCameraAvailable: Bool) -> StackProjectIconPickerViewModel {
        analytics.track(.buttonTap(.changeProjectIcon, on: .projectEditor))
        return StackProjectIconPickerViewModel(
            name: uiState.name,
            items: uiState.selection,
            draft: uiState.iconDraft,
            apps: StackProjectIconAppOption.options(for: uiState.selection, inventory: inventory),
            isCameraAvailable: isCameraAvailable,
            files: iconFiles,
            processor: photoProcessor,
            analytics: analytics
        ) { [weak self] draft in
            self?.applyIcon(draft)
        }
    }

    /// The sheet's OK. A photo staged earlier and now replaced is dropped.
    func applyIcon(_ draft: StackProjectIconDraft) {
        if let previous = uiState.iconDraft.stagedPhoto, previous != draft.stagedPhoto {
            iconFiles.discard(staged: previous)
        }
        uiState.iconDraft = draft
        refreshTile()
    }

    func discardDraft() {
        if let staged = uiState.iconDraft.stagedPhoto {
            iconFiles.discard(staged: staged)
            uiState.iconDraft.stagedPhoto = nil
        }
    }

    /// The draft's appearance as it will be stored: a staged photo is copied
    /// into the store (`committed` gets its file name).
    private func committedAppearance(_ committed: inout String?) throws -> StackProjectAppearance {
        var appearance = uiState.iconDraft.appearance
        if let staged = uiState.iconDraft.stagedPhoto {
            let fileName = try iconFiles.commit(staged: staged)
            committed = fileName
            appearance.icon = .photo(fileName: fileName)
        }
        return appearance
    }

    private func refreshTile() {
        let inventory = inventory
        uiState.tile = StackProjectTile(
            name: uiState.name, appearance: uiState.iconDraft.appearance, items: uiState.selection,
            stagedPhoto: uiState.iconDraft.stagedPhoto,
            photoURL: iconFiles.url(for:),
            app: { item in
                inventory.resolve(item).flatMap { resolved in resolved.iconURL.map { ($0, resolved.title) } }
            }
        )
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
        // An app icon follows the selection: unlinking the app falls back.
        refreshTile()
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
