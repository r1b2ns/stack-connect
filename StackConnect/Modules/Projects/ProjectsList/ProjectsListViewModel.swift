import Combine
import Foundation

// MARK: - Protocol

@MainActor
protocol ProjectsListViewModelProtocol: ObservableObject {
    var uiState: ProjectsListUiState { get set }
    func load() async
    /// Loads what the "apps without a project" card matches over (stored
    /// data, then the Firebase apps live), once per screen. Never blocks the
    /// list: the card shows when the groups are ready.
    func loadSuggestions() async
    /// Drag to reorder (not while searching).
    func move(from source: IndexSet, to destination: Int) async
}

// MARK: - UiState

/// A project card: icon, name, how many items it links and which services.
struct ProjectsListItem: Identifiable, Hashable {
    let id: UUID
    let name: String
    let color: ProjectColor
    let linkCount: Int
    let services: [ProjectLinkService]

    init(project: ProjectModel) {
        self.id = project.id
        self.name = project.name
        self.color = project.colorKey
        self.linkCount = project.visibleLinks.count
        self.services = project.linkedServices
    }

    /// "3 items linked"
    var linkCountText: String {
        ProjectCopy.itemsLinked(linkCount)
    }
}

struct ProjectsListUiState {
    var items: [ProjectsListItem] = []
    var hasLoaded = false
    var searchText = ""
    var errorMessage: String?
    /// Store apps in no project that match an item of another service
    /// (`ProjectSuggestionEngine.unlinkedGroups`).
    var unlinkedGroups: [SuggestionGroup] = []

    var isSearching: Bool { StackSearch.isActive(searchText) }

    /// The "N apps without a project" card, under the projects.
    var showsSuggestionsCard: Bool {
        hasLoaded && !unlinkedGroups.isEmpty && !isSearching
    }

    /// "3 apps without a project"
    var suggestionsCardTitle: String {
        String(localized: "\(unlinkedGroups.count) apps without a project", comment: "Projects list: title of the card suggesting projects for apps that belong to no project.")
    }

    var filteredItems: [ProjectsListItem] {
        StackSearch.filter(items, query: searchText) { [$0.name] }
    }
}

// MARK: - Implementation

@MainActor
final class ProjectsListViewModel: ProjectsListViewModelProtocol {

    @Published var uiState = ProjectsListUiState()

    private let store: ProjectStoring
    private let candidates: ProjectLinkCandidatesLoading
    private let firebaseCatalog: FirebaseProjectCataloging
    private var cancellables = Set<AnyCancellable>()
    /// The projects of the last load, to leave their items out of the groups.
    private var projects: [ProjectModel] = []
    /// What the groups are computed over, cached for the screen's lifetime:
    /// a project change only recomputes the groups.
    private var inventory: ProjectSuggestionInventory?
    private var isLoadingSuggestions = false

    init(
        store: ProjectStoring? = nil,
        candidates: ProjectLinkCandidatesLoading? = nil,
        firebaseCatalog: FirebaseProjectCataloging? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store ?? ProjectStore.live()
        self.candidates = candidates ?? ProjectLinkCandidatesLoader(storage: SwiftDataStorable.shared)
        self.firebaseCatalog = firebaseCatalog ?? LiveFirebaseProjectCatalog()
        notificationCenter.publisher(for: .projectsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.load() }
            }
            .store(in: &cancellables)
    }

    func load() async {
        do {
            projects = try await store.projects()
            uiState.items = projects.map(ProjectsListItem.init)
            uiState.errorMessage = nil
        } catch {
            Log.print.error("[Projects] Load failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
        }
        uiState.hasLoaded = true
        recomputeGroups()
    }

    // MARK: - Suggestions

    func loadSuggestions() async {
        guard inventory == nil, !isLoadingSuggestions else { return }
        isLoadingSuggestions = true
        defer { isLoadingSuggestions = false }

        // Stored data first, so the card can show offline.
        var current = await candidates.suggestionInventory()
        inventory = current
        recomputeGroups()

        let accounts = await candidates.firebaseAccounts()
        guard !accounts.isEmpty else { return }
        let loader = ProjectSuggestionFirebaseLoader(catalog: firebaseCatalog)
        current = await loader.withLiveProjects(current, accounts: accounts)
        current = await loader.withApps(current, accounts: accounts)
        inventory = current
        recomputeGroups()
    }

    /// The groups over the cached inventory and the loaded projects. Only
    /// once both are known, so linked items never flash in the card.
    private func recomputeGroups() {
        guard uiState.hasLoaded, let inventory else { return }
        uiState.unlinkedGroups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: projects)
        Log.print.info("[Projects] \(self.uiState.unlinkedGroups.count) groups of apps without a project")
    }

    func move(from source: IndexSet, to destination: Int) async {
        guard !uiState.isSearching else { return }
        var items = uiState.items
        items.move(fromOffsets: source, toOffset: destination)
        uiState.items = items
        do {
            try await store.reorder(ids: items.map(\.id))
        } catch {
            Log.print.error("[Projects] Reorder failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
            await load()
        }
    }
}
