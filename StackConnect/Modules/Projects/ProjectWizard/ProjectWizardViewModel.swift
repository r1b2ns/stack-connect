import Combine
import Foundation

// MARK: - Mode and steps

/// What the wizard does.
enum ProjectWizardMode: Hashable {
    /// New project: identity → links → review.
    case create
    /// The linking step alone, to add items to an existing project
    /// (Project services › "Link app, project or repository").
    case addLinks(projectId: UUID)
}

/// What a new project starts from (identity step).
enum ProjectWizardStart: Hashable, CaseIterable {
    /// An App Store or Google Play app: prefills the name and suggests the
    /// same product in the other accounts (`ProjectSuggestionEngine`).
    case app
    /// Nothing: the user links items by hand.
    case empty

    /// - Parameter showsGooglePlay: `FeatureFlags.showsProvider(.googlePlay,
    ///   accounts:)`; when `false` the copy never names Google Play (App
    ///   Review guideline 2.3.10).
    func title(showsGooglePlay: Bool) -> String {
        switch self {
        case .app where showsGooglePlay:
            return String(localized: "An App Store or Google Play app", comment: "Project wizard: start option that prefills the project from one of the user's store apps.")
        case .app:
            return String(localized: "An App Store app", comment: "Project wizard: start option that prefills the project from one of the user's App Store apps (shown while Google Play is hidden).")
        case .empty:
            return String(localized: "Empty project", comment: "Project wizard: start option without a starting app.")
        }
    }

    var systemImage: String {
        switch self {
        case .app:   return "app.badge"
        case .empty: return "square.dashed"
        }
    }
}

enum ProjectWizardStep: Int, CaseIterable, Hashable {
    /// Name and color.
    case identity
    /// Linking: the suggestions of the starting app (if any) on top, then
    /// the user's items grouped by service and account, any number per
    /// service.
    case links
    /// What will be created.
    case review

    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .identity: return .projectWizardIdentity
        case .links:    return .projectWizardLinks
        case .review:   return .projectWizardReview
        }
    }
}

// MARK: - Protocol

@MainActor
protocol ProjectWizardViewModelProtocol: ObservableObject {
    var uiState: ProjectWizardUiState { get set }
    /// Reads the items the user can link (stored first, then the Firebase
    /// projects live) and, when adding, what the project already links.
    func load() async
    /// Start from an app or from an empty project (create mode).
    func setStart(_ start: ProjectWizardStart)
    /// Picks the app the project starts from: prefills the name and loads
    /// the suggestions (Firebase apps live), preselecting exact matches.
    func selectOrigin(_ item: LinkedItemRef) async
    func toggle(_ item: LinkedItemRef)
    func goBack()
    /// Continue / Create Project / Add.
    func primaryAction() async
}

// MARK: - UiState

struct ProjectWizardUiState {
    let mode: ProjectWizardMode
    var step: ProjectWizardStep
    var name = ""
    var color: ProjectColor = .blue
    var sections: [ProjectLinkCandidateSection] = []
    var hasLoadedCandidates = false
    /// Picked items, in the order they were picked.
    var selection: [LinkedItemRef] = []
    /// Items the project already links (add mode): shown, not selectable.
    var alreadyLinked: Set<LinkedItemRef> = []
    var searchText = ""
    /// What the project starts from (create mode).
    var start: ProjectWizardStart = .app
    /// The app the project starts from.
    var origin: LinkedItemRef?
    /// The origin's suggestions (`ProjectSuggestionEngine`), origin first.
    var suggestions: [SuggestedLink] = []
    /// The Firebase apps used for matching are loading.
    var isLoadingSuggestions = false
    var originSearchText = ""
    var isSaving = false
    var errorMessage: String?
    /// Set once done: the created project (create) or the project the links
    /// were added to. The view closes the wizard.
    var finishedProjectId: UUID?
    /// Whether the copy may name Google Play: the single policy
    /// `FeatureFlags.showsProvider(.googlePlay, accounts:)` (flag ON or a
    /// Google Play account stored; App Review guideline 2.3.10).
    var showsGooglePlay: Bool

    init(mode: ProjectWizardMode, showsGooglePlay: Bool = false) {
        self.mode = mode
        self.step = mode == .create ? .identity : .links
        self.showsGooglePlay = showsGooglePlay
    }

    // MARK: Steps

    var steps: [ProjectWizardStep] {
        mode == .create ? ProjectWizardStep.allCases : [.links]
    }

    var stepIndex: Int { steps.firstIndex(of: step) ?? 0 }

    var progress: Double {
        Double(stepIndex + 1) / Double(max(steps.count, 1))
    }

    var stepLabel: String {
        String(localized: "Step \(stepIndex + 1) of \(steps.count)", comment: "Project wizard: progress label, e.g. Step 1 of 3.")
    }

    var canGoBack: Bool { stepIndex > 0 && !isSaving }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canContinue: Bool {
        guard !isSaving else { return false }
        switch step {
        case .identity: return !trimmedName.isEmpty && (!needsOrigin || origin != nil)
        case .links:    return mode == .create || !selection.isEmpty
        case .review:   return !trimmedName.isEmpty
        }
    }

    // MARK: Copy

    var headerTitle: String {
        switch mode {
        case .create:   return String(localized: "New Project", comment: "Project wizard: navigation title when creating a project.")
        case .addLinks: return String(localized: "Link Items", comment: "Project wizard: navigation title when adding items to a project.")
        }
    }

    var title: String {
        switch step {
        case .identity: return String(localized: "Name your project", comment: "Project wizard: identity step title.")
        case .links:    return String(localized: "Link apps and projects", comment: "Project wizard: linking step title.")
        // Its own key: "Review" is also a customer review (pt-BR
        // "Avaliação"), which reads wrong as a step that checks the project.
        case .review:   return String(localized: "projectWizard.step.review", defaultValue: "Review", comment: "Project wizard: title of the last step, where the user checks the project before creating it (to review, not a customer review).")
        }
    }

    var caption: String {
        switch step {
        case .identity:
            return String(localized: "Usually the product's name. Pick a color to tell projects apart.", comment: "Project wizard: identity step caption.")
        case .links:
            return String(localized: "Pick any number of items from any account. You can change them later.", comment: "Project wizard: linking step caption.")
        case .review:
            return String(localized: "The project only points at these items. Nothing is copied or changed in your accounts.", comment: "Project wizard: review step caption.")
        }
    }

    /// The title of a "Start from" option.
    func startTitle(_ start: ProjectWizardStart) -> String {
        start.title(showsGooglePlay: showsGooglePlay)
    }

    /// The linking step when there is no account.
    var noAccountsMessage: String {
        if showsGooglePlay {
            return String(localized: "Connect an App Store Connect, Google Play or Firebase account first: a project links items from your accounts.", comment: "Project wizard: linking step when there is no account.")
        }
        return String(localized: "Connect an App Store Connect or Firebase account first: a project links items from your accounts.", comment: "Project wizard: linking step when there is no account (shown while Google Play is hidden).")
    }

    var primaryTitle: String {
        switch step {
        case .identity:
            return String(localized: "Continue")
        case .links:
            if mode == .create { return String(localized: "Continue") }
            // Nothing picked: the button is disabled and reads "Link", not
            // "Link 0 Items".
            if selection.isEmpty {
                return String(localized: "Link", comment: "Project wizard: button that adds the picked items to the project, while none is picked (disabled).")
            }
            return String(localized: "Link \(selection.count) Items", comment: "Project wizard: button that adds the picked items to the project.")
        case .review:
            return String(localized: "Create Project", comment: "Projects: button that opens the new project wizard.")
        }
    }

    // MARK: Start

    /// The store apps the project can start from: App Store and Google Play
    /// sections with at least one app.
    var originSections: [ProjectLinkCandidateSection] {
        sections.filter { ($0.service == .appStore || $0.service == .googlePlay) && !$0.candidates.isEmpty }
    }

    /// `originSections` matching `originSearchText`.
    var filteredOriginSections: [ProjectLinkCandidateSection] {
        guard StackSearch.isActive(originSearchText) else { return originSections }
        return originSections.compactMap { section in
            var section = section
            section.candidates = StackSearch.filter(section.candidates, query: originSearchText) { [$0.title, $0.detail] }
            return section.candidates.isEmpty ? nil : section
        }
    }

    /// The "Start from" choice shows when creating, once there is a store
    /// app to start from.
    var showsStartChoice: Bool {
        mode == .create && hasLoadedCandidates && !originSections.isEmpty
    }

    /// Continuing needs a starting app: "Start from an app" is chosen and
    /// there is (or may be, while loading) an app to pick.
    var needsOrigin: Bool {
        mode == .create && start == .app && (!hasLoadedCandidates || !originSections.isEmpty)
    }

    var originCandidate: ProjectLinkCandidate? {
        guard let origin else { return nil }
        return candidate(for: origin)
    }

    func candidate(for item: LinkedItemRef) -> ProjectLinkCandidate? {
        for section in sections {
            if let candidate = section.candidates.first(where: { $0.item == item }) { return candidate }
        }
        return nil
    }

    /// The "Suggested" section of the linking step, above the manual ones
    /// (hidden while searching).
    var showsSuggestions: Bool {
        mode == .create && start == .app && origin != nil && !isSearching
            && (!suggestions.isEmpty || isLoadingSuggestions)
    }

    // MARK: Linking

    var isSearching: Bool { StackSearch.isActive(searchText) }

    /// The sections with the candidates matching the search; while
    /// searching, sections without a match are left out.
    var filteredSections: [ProjectLinkCandidateSection] {
        guard isSearching else { return sections }
        return sections.compactMap { section in
            var section = section
            section.candidates = StackSearch.filter(section.candidates, query: searchText) { [$0.title, $0.detail] }
            return section.candidates.isEmpty ? nil : section
        }
    }

    func isSelected(_ item: LinkedItemRef) -> Bool {
        selection.contains(item)
    }

    /// The picked candidates, grouped like the linking step (review).
    var selectedSections: [ProjectLinkCandidateSection] {
        let picked = Set(selection)
        return sections.compactMap { section in
            var section = section
            section.candidates = section.candidates.filter { picked.contains($0.item) }
            section.isLoading = false
            section.errorMessage = nil
            return section.candidates.isEmpty ? nil : section
        }
    }
}

// MARK: - Implementation

@MainActor
final class ProjectWizardViewModel: ProjectWizardViewModelProtocol {

    @Published var uiState: ProjectWizardUiState

    private let store: ProjectStoring
    private let candidates: ProjectLinkCandidatesLoading
    private let firebaseCatalog: FirebaseProjectCataloging
    private let featureFlags: FeatureFlags
    private var flagCancellable: AnyCancellable?
    private var catalog = FirebaseCatalog.empty

    // Suggestions
    private var firebaseAccounts: [AccountModel] = []
    private var firebaseProjectsTask: Task<Void, Never>?
    private var firebaseAppsTask: Task<Void, Never>?
    private var hasFirebaseAppsLoaded = false
    /// Stored data, completed with the Firebase apps once loaded.
    private var inventory: ProjectSuggestionInventory?
    /// Suggestions already shown for the current origin: preselection
    /// applies once per item, so unchecking one sticks.
    private var presentedSuggestions = Set<LinkedItemRef>()
    /// Items the suggestions checked and the user didn't touch since: they
    /// go away when the origin changes.
    private var autoSelected = Set<LinkedItemRef>()
    /// The name the origin filled in; replaced when the origin changes.
    private var prefilledName: String?
    /// Bumped by each origin change, so a late result never wins.
    private var suggestionsGeneration = 0

    /// `group`: a group of the projects list's "apps without a project"
    /// card. The wizard starts from its origin, with its items as the
    /// suggestions (preselected per `isPreselected`).
    init(
        mode: ProjectWizardMode,
        group: SuggestionGroup? = nil,
        store: ProjectStoring? = nil,
        candidates: ProjectLinkCandidatesLoading? = nil,
        firebaseCatalog: FirebaseProjectCataloging? = nil,
        featureFlags: FeatureFlags = .shared,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        // Until the stored accounts are read, only the flag can show Google Play.
        self.uiState = ProjectWizardUiState(mode: mode, showsGooglePlay: featureFlags.canAddAccounts(of: .googlePlay))
        self.store = store ?? ProjectStore.live()
        self.candidates = candidates ?? ProjectLinkCandidatesLoader(storage: SwiftDataStorable.shared)
        self.firebaseCatalog = firebaseCatalog ?? LiveFirebaseProjectCatalog()
        self.featureFlags = featureFlags
        if let group, mode == .create {
            prefill(from: group)
        }
        // Remote Config changed `googlePlayAccounts`: the Google Play
        // candidates follow on the open wizard.
        flagCancellable = (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.refreshGooglePlayVisibility() }
            }
    }

    /// `showsGooglePlay` from the current flag and the stored accounts.
    func refreshGooglePlayVisibility() async {
        uiState.showsGooglePlay = featureFlags.showsProvider(.googlePlay, accounts: await candidates.accounts())
    }

    private func prefill(from group: SuggestionGroup) {
        uiState.start = .app
        uiState.origin = group.origin.item
        uiState.name = group.name
        prefilledName = group.name
        uiState.suggestions = group.links
        presentedSuggestions = Set(group.links.map(\.item))
        uiState.selection = group.preselectedItems
        autoSelected = Set(group.preselectedItems)
    }

    func load() async {
        if case .addLinks(let projectId) = uiState.mode {
            do {
                let project = try await store.project(id: projectId)
                uiState.alreadyLinked = Set(project?.links.map(\.item) ?? [])
            } catch {
                Log.print.error("[ProjectWizard] Load project failed: \(error.localizedDescription)")
            }
        }
        uiState.showsGooglePlay = featureFlags.showsProvider(.googlePlay, accounts: await candidates.accounts())
        // Offline first: what storage has, then the Firebase projects live.
        uiState.sections = await candidates.sections(firebase: catalog)
        uiState.hasLoadedCandidates = true
        let task = Task { await self.loadFirebaseProjects() }
        firebaseProjectsTask = task
        await task.value
    }

    private func loadFirebaseProjects() async {
        let accounts = await candidates.firebaseAccounts()
        firebaseAccounts = accounts
        for account in accounts {
            setFirebaseSection(account.id) { $0.isLoading = true; $0.errorMessage = nil }
            do {
                let projects = try await firebaseCatalog.projects(of: account)
                catalog.setLive(projects, accountId: account.id)
                setFirebaseSection(account.id) {
                    $0.candidates = ProjectLinkCandidatesLoader.firebaseCandidates(projects, accountId: account.id)
                    $0.isLoading = false
                }
                Log.print.info("[ProjectWizard] Loaded \(projects.count) Firebase projects")
            } catch {
                Log.print.error("[ProjectWizard] Firebase projects failed: \(error.localizedDescription)")
                let message = (error as? FirebaseProjectCatalogError) == .missingCredentials
                    ? String(localized: "No credentials found for this account.")
                    : error.userFacingMessage
                setFirebaseSection(account.id) {
                    $0.isLoading = false
                    $0.errorMessage = message
                }
            }
        }
    }

    private func setFirebaseSection(_ accountId: String, _ change: (inout ProjectLinkCandidateSection) -> Void) {
        guard let index = uiState.sections.firstIndex(where: { $0.accountId == accountId && $0.service == .firebase }) else { return }
        change(&uiState.sections[index])
    }

    // MARK: - Start

    func setStart(_ start: ProjectWizardStart) {
        guard start != uiState.start else { return }
        uiState.start = start
        if start == .empty {
            suggestionsGeneration += 1
            resetSuggestions()
            uiState.origin = nil
            uiState.isLoadingSuggestions = false
        }
    }

    func selectOrigin(_ item: LinkedItemRef) async {
        guard uiState.mode == .create, item != uiState.origin else { return }
        uiState.start = .app
        uiState.origin = item
        if let title = uiState.candidate(for: item)?.title,
           uiState.trimmedName.isEmpty || uiState.name == prefilledName {
            uiState.name = title
            prefilledName = title
        }
        resetSuggestions()
        await refreshSuggestions(for: item)
    }

    /// Suggestions from what is known now, then again once the Firebase
    /// apps are loaded. A Firebase failure only means fewer suggestions.
    private func refreshSuggestions(for origin: LinkedItemRef) async {
        suggestionsGeneration += 1
        let generation = suggestionsGeneration
        if inventory == nil {
            inventory = await candidates.suggestionInventory()
        }
        guard generation == suggestionsGeneration else { return }
        applySuggestions(for: origin)

        guard !hasFirebaseAppsLoaded else { return }
        uiState.isLoadingSuggestions = true
        await loadFirebaseAppsOnce()
        // A newer origin (or "Empty project") took over meanwhile.
        guard generation == suggestionsGeneration else { return }
        uiState.isLoadingSuggestions = false
        applySuggestions(for: origin)
    }

    /// Loads the Firebase apps once per wizard, shared by origin changes.
    private func loadFirebaseAppsOnce() async {
        if let task = firebaseAppsTask {
            await task.value
            return
        }
        let task = Task { await self.loadFirebaseApps() }
        firebaseAppsTask = task
        await task.value
    }

    private func loadFirebaseApps() async {
        // The live project lists first (started by `load()`).
        await firebaseProjectsTask?.value
        guard var current = inventory else { return }
        for account in firebaseAccounts where catalog.isLive(accountId: account.id) {
            current.setFirebaseProjects(catalog.projects(of: account.id), accountId: account.id)
        }
        current = await ProjectSuggestionFirebaseLoader(catalog: firebaseCatalog).withApps(current, accounts: firebaseAccounts)
        inventory = current
        hasFirebaseAppsLoaded = true
    }

    private func applySuggestions(for origin: LinkedItemRef) {
        guard let inventory else { return }
        let suggestions = ProjectSuggestionEngine.suggestions(startingFrom: origin, in: inventory)
        uiState.suggestions = suggestions
        for suggestion in suggestions where !presentedSuggestions.contains(suggestion.item) {
            presentedSuggestions.insert(suggestion.item)
            guard suggestion.isPreselected,
                  !uiState.selection.contains(suggestion.item),
                  !uiState.alreadyLinked.contains(suggestion.item)
            else { continue }
            uiState.selection.append(suggestion.item)
            autoSelected.insert(suggestion.item)
        }
        Log.print.info("[ProjectWizard] \(suggestions.count) suggestions")
    }

    /// Drops the previous origin's suggestions and the items they checked
    /// (unless the user touched them).
    private func resetSuggestions() {
        uiState.selection.removeAll { autoSelected.contains($0) }
        autoSelected.removeAll()
        presentedSuggestions.removeAll()
        uiState.suggestions = []
    }

    // MARK: - Selection

    func toggle(_ item: LinkedItemRef) {
        guard !uiState.alreadyLinked.contains(item) else { return }
        autoSelected.remove(item)
        if let index = uiState.selection.firstIndex(of: item) {
            uiState.selection.remove(at: index)
        } else {
            uiState.selection.append(item)
        }
    }

    // MARK: - Steps

    func goBack() {
        guard uiState.canGoBack else { return }
        uiState.errorMessage = nil
        uiState.step = uiState.steps[uiState.stepIndex - 1]
    }

    func primaryAction() async {
        guard uiState.canContinue else { return }
        uiState.errorMessage = nil
        switch (uiState.step, uiState.mode) {
        case (.identity, _):
            uiState.step = .links
        case (.links, .create):
            uiState.step = .review
        case (.links, .addLinks(let projectId)):
            await addLinks(to: projectId)
        case (.review, _):
            await create()
        }
    }

    private func create() async {
        uiState.isSaving = true
        defer { uiState.isSaving = false }
        do {
            // The default dashboard is set here only (see `ProjectDashboardDefaults`).
            let project = try await store.create(
                name: uiState.trimmedName,
                color: uiState.color,
                items: uiState.selection,
                dashboard: ProjectDashboardDefaults.configurations(for: uiState.selection)
            )
            uiState.finishedProjectId = project.id
        } catch {
            Log.print.error("[ProjectWizard] Create failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
        }
    }

    private func addLinks(to projectId: UUID) async {
        uiState.isSaving = true
        defer { uiState.isSaving = false }
        do {
            try await store.addLinks(uiState.selection, to: projectId)
            uiState.finishedProjectId = projectId
        } catch {
            Log.print.error("[ProjectWizard] Add links failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
        }
    }
}
