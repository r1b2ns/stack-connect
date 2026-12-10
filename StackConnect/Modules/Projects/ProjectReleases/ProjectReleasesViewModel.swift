import Combine
import Foundation
import StackCore
import StackProtocols

// MARK: - Protocol

/// The Releases segment of a project's home (plan `projects.md` §7): the
/// versions found across the project's links and, for the one picked, the
/// merged timeline of its events.
@MainActor
protocol ProjectReleasesViewModelProtocol: ObservableObject {
    var uiState: ProjectReleasesUiState { get set }
    /// Loads the scope's events: stored ones first, then fresh ones. Does
    /// nothing when this scope is already loaded.
    func load(scope: ProjectScope) async
    /// Pull to refresh: fetches the fresh events again.
    func refresh() async
    func selectVersion(_ key: String)
    /// Reads the stored accounts to decide whether the copy may name Google
    /// Play (`FeatureFlags.showsProvider(.googlePlay, accounts:)`).
    func loadGooglePlayVisibility() async
}

// MARK: - UiState

struct ProjectReleasesUiState {

    enum Phase: Equatable {
        case idle
        case loading
        case loaded
    }

    var phase: Phase = .idle
    /// Fresh events are being fetched (stored ones may already show).
    var isFetching = false
    var events: [ProjectReleaseEvent] = [] {
        didSet { rebuild() }
    }
    /// The version picked (`ProjectReleaseVersion.key`).
    var selectedVersion: String? {
        didSet { rebuildTimeline() }
    }
    /// The user picked `selectedVersion`: fresh events don't move it to a
    /// newer version (until it disappears).
    var isVersionPinned = false
    /// The versions found, newest first.
    private(set) var versions: [ProjectReleaseVersion] = []
    /// The picked version's events, newest first.
    private(set) var timeline: [ProjectReleaseEvent] = []
    /// Whether the copy may name Google Play: the single policy
    /// `FeatureFlags.showsProvider(.googlePlay, accounts:)` (flag ON or a
    /// Google Play account stored; App Review guideline 2.3.10).
    var showsGooglePlay = false

    /// The project links no store app.
    var noSourcesMessage: String {
        if showsGooglePlay {
            return String(localized: "Link App Store or Google Play apps to follow their versions here.",
                          comment: "Project home: Releases when the project links no store app.")
        }
        return String(localized: "Link App Store apps to follow their versions here.",
                      comment: "Project home: Releases when the project links no store app (shown while Google Play is hidden).")
    }

    /// No version found across the project's links.
    var emptyMessage: String {
        if showsGooglePlay {
            return String(localized: "Versions show up here once the project's apps have an App Store version, a build or a Google Play release.",
                          comment: "Project releases: no version found across the project's links.")
        }
        return String(localized: "Versions show up here once the project's apps have an App Store version or a build.",
                      comment: "Project releases: no version found across the project's links (shown while Google Play is hidden).")
    }

    var selected: ProjectReleaseVersion? {
        versions.first { $0.key == selectedVersion }
    }

    /// Loaded and fetched, and no version found.
    var showsEmpty: Bool {
        phase == .loaded && !isFetching && versions.isEmpty
    }

    /// Nothing to show yet: the spinner.
    var showsLoading: Bool {
        versions.isEmpty && (phase != .loaded || isFetching)
    }

    /// Keeps the version the user picked while it is still found; otherwise
    /// the newest.
    private mutating func rebuild() {
        versions = ProjectReleaseTimelineBuilder.versions(in: events)
        if isVersionPinned, let selectedVersion, versions.contains(where: { $0.key == selectedVersion }) {
            rebuildTimeline()
        } else {
            isVersionPinned = false
            if selectedVersion == versions.first?.key {
                rebuildTimeline()
            } else {
                selectedVersion = versions.first?.key
            }
        }
    }

    private mutating func rebuildTimeline() {
        timeline = selectedVersion.map { ProjectReleaseTimelineBuilder.timeline(for: $0, in: events) } ?? []
    }
}

// MARK: - Implementation

@MainActor
final class ProjectReleasesViewModel: ProjectReleasesViewModelProtocol {

    @Published var uiState = ProjectReleasesUiState()

    private let sources: [any ProjectReleaseEventSource]
    private let analytics: AnalyticsTracking
    private let storage: PersistentStorable
    private let featureFlags: FeatureFlags
    private var loadedScope: ProjectScope?
    private var flagCancellable: AnyCancellable?
    /// Each source's events, by `ProjectReleaseEventSource.name`.
    private var eventsBySource: [String: [ProjectReleaseEvent]] = [:]

    init(
        sources: [any ProjectReleaseEventSource],
        analytics: AnalyticsTracking = AnalyticsService.shared,
        storage: PersistentStorable? = nil,
        featureFlags: FeatureFlags = .shared,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        self.sources = sources
        self.analytics = analytics
        self.storage = storage ?? SwiftDataStorable.shared
        self.featureFlags = featureFlags
        // Until the stored accounts are read, only the flag can show Google Play.
        uiState.showsGooglePlay = featureFlags.canAddAccounts(of: .googlePlay)
        // Remote Config changed `googlePlayAccounts`: the Google Play filter follows.
        flagCancellable = (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.loadGooglePlayVisibility() }
            }
    }

    /// App Store, Google Play, Remote Config and the code hosts (tags,
    /// commits and merged pull requests).
    static func live(
        storage: PersistentStorable = SwiftDataStorable.shared,
        keychain: KeyStorable = KeychainStorable.shared,
        firebaseWidgets: FirebaseAnalyticsWidgetRefreshing? = nil
    ) -> ProjectReleasesViewModel {
        let refresher = firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage)
        return ProjectReleasesViewModel(sources: [
            AppStoreReleaseEventSource(storage: storage, fetcher: LiveAppStoreReleaseFetcher(keychain: keychain)),
            GooglePlayReleaseEventSource(storage: storage),
            RemoteConfigReleaseEventSource(
                storage: storage,
                fetcher: LiveRemoteConfigVersionsFetcher(keychain: keychain),
                projectNames: { refresher.currentSnapshot()?.projectNames ?? [:] }
            ),
            CodeHostReleaseEventSource(storage: storage, providers: LiveCodeHostProviderResolver(keychain: keychain))
        ], storage: storage)
    }

    func loadGooglePlayVisibility() async {
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        uiState.showsGooglePlay = featureFlags.showsProvider(.googlePlay, accounts: accounts)
    }

    func load(scope: ProjectScope) async {
        guard scope != loadedScope else { return }
        loadedScope = scope
        eventsBySource = [:]
        uiState.isVersionPinned = false
        uiState.events = []
        uiState.phase = .loading

        for source in sources {
            eventsBySource[source.name] = await source.storedEvents(in: scope)
        }
        guard scope == loadedScope else { return }
        publish()
        uiState.phase = .loaded
        await fetch(scope: scope)
    }

    func refresh() async {
        guard let scope = loadedScope else { return }
        await fetch(scope: scope)
    }

    func selectVersion(_ key: String) {
        guard key != uiState.selectedVersion else { return }
        analytics.track(.buttonTap(.releaseVersion, on: .projectHome))
        uiState.isVersionPinned = true
        uiState.selectedVersion = key
    }

    // MARK: - Private

    private func fetch(scope: ProjectScope) async {
        uiState.isFetching = true
        defer { if scope == loadedScope { uiState.isFetching = false } }
        for source in sources {
            guard let fresh = await source.fetchedEvents(in: scope) else { continue }
            guard scope == loadedScope else { return }
            eventsBySource[source.name] = fresh
            publish()
        }
        Log.print.info("[ProjectReleases] \(self.uiState.events.count) events, \(self.uiState.versions.count) versions")
    }

    private func publish() {
        uiState.events = sources.flatMap { eventsBySource[$0.name] ?? [] }
    }
}
