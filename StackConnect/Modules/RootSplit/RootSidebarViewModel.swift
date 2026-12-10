import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RootSidebarViewModelProtocol: ObservableObject {
    var uiState: RootSidebarUiState { get }
    /// Reloads the accounts and the release queue counts from storage.
    /// Returns `false` when the accounts could not be read.
    @discardableResult
    func load() async -> Bool
    /// The Refresh button / pull to refresh of a release queue column: reloads,
    /// then tracks a `refresh` action with its outcome on the queue's screen.
    func refresh(_ queue: RootReleaseQueue) async
    /// The loaded account with `id`, or `nil` when it is gone.
    func account(id: String) -> AccountModel?
    /// The Home widget backing a release queue (its rows fill the middle column).
    func widget(for queue: RootReleaseQueue) -> any HomeWidget
}

// MARK: - UiState

struct RootSidebarProviderSection: Identifiable, Equatable {
    let provider: ProviderType
    var accounts: [AccountModel]
    /// New accounts of `provider` may be added (its "Add Account" row and
    /// header button, `FeatureFlags.canAddAccounts(of:)`).
    var canAddAccounts = true

    var id: ProviderType { provider }
}

/// A project row of the sidebar's Projects section (flag `projects`).
struct RootSidebarProject: Identifiable, Equatable {
    let id: UUID
    let name: String
    let color: ProjectColor
}

struct RootSidebarUiState {
    /// One section per store, in sidebar order, accounts sorted by name.
    var providerSections: [RootSidebarProviderSection] = RootSidebarViewModel.sections(from: [])
    var queueCounts: [RootReleaseQueue: Int] = [:]
    /// Problems of the accounts (`AccountStatusResolving`), keyed by account
    /// id; accounts without one are absent.
    var accountStatuses: [String: AccountStatus] = [:]
    var hasLoaded = false
    /// The Authenticator item (flag `authenticator`).
    var showsAuthenticator = false
    /// The Projects section (flag `projects`).
    var showsProjects = false
    /// The Dashboard item is Today (flag `today`).
    var showsToday = false
    /// The user's projects, in the projects list's order (empty with the
    /// flag OFF).
    var projects: [RootSidebarProject] = []

    /// What the feature flags let the sidebar offer; the split coordinator
    /// watches it to move off an item that a flag change removed.
    var features: RootSidebarFeatures {
        RootSidebarFeatures(
            showsAuthenticator: showsAuthenticator,
            showsProjects: showsProjects,
            showsToday: showsToday,
            addableProviders: Set(providerSections.filter(\.canAddAccounts).map(\.provider))
        )
    }
}

/// The flag-driven part of the sidebar (`RootSidebarUiState.features`).
struct RootSidebarFeatures: Equatable {
    var showsAuthenticator = false
    var showsProjects = false
    var showsToday = false
    /// Stores whose "Add Account" row shows.
    var addableProviders: Set<ProviderType> = []
}

// MARK: - Implementation

/// Data of the split view sidebar: the accounts of each store and the release
/// queue counters. Offline-first: everything comes from local storage; it
/// reloads when a sync finishes (`reloadTrigger`).
@MainActor
final class RootSidebarViewModel: RootSidebarViewModelProtocol {

    /// Store order of the sidebar (App Store Connect, Google Play, Firebase,
    /// then the code hosts, each shown only with its flag ON or an account).
    nonisolated static let providerOrder: [ProviderType] = [.apple, .googlePlay, .firebase, .github, .gitlab, .azureDevOps]


    @Published private(set) var uiState = RootSidebarUiState()

    private let storage: PersistentStorable
    private let queueWidgets: [RootReleaseQueue: any HomeWidget]
    private let queueCounter: (any HomeWidget) -> Int
    private let analytics: AnalyticsTracking
    private let featureFlags: FeatureFlags
    private let statusProvider: AccountStatusProviding
    private let projectStore: ProjectStoring
    private var cancellables = Set<AnyCancellable>()

    /// - Parameters:
    ///   - reloadTrigger: emits when the stored data changed (default: every
    ///     finished sync).
    ///   - queueCounter: rows of a queue widget; injected for tests.
    init(
        storage: PersistentStorable? = nil,
        reloadTrigger: AnyPublisher<Void, Never>? = nil,
        queueCounter: ((any HomeWidget) -> Int)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        statusProvider: AccountStatusProviding? = nil,
        projectStore: ProjectStoring? = nil,
        notificationCenter: NotificationCenter = .default,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.projectStore = projectStore ?? ProjectStore.store(for: storage, notificationCenter: notificationCenter)
        self.storage = storage
        self.analytics = analytics
        self.featureFlags = featureFlags
        // Sign-in changes only: a finished sync already reloads through `reloadTrigger`.
        self.statusProvider = statusProvider ?? AccountStatusService(
            storage: storage,
            keychain: KeychainStorable.shared,
            syncFinished: Empty<Void, Never>().eraseToAnyPublisher()
        )
        self.queueWidgets = Dictionary(uniqueKeysWithValues: RootReleaseQueue.allCases.map { queue in
            (queue, HomeWidgetRegistry.make(for: HomeWidgetConfiguration(kind: queue.widgetKind), storage: storage))
        })
        self.queueCounter = queueCounter ?? Self.entryCount
        readFeatureFlags()

        (reloadTrigger ?? Self.syncFinished)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.load() }
            }
            .store(in: &cancellables)

        // A sign-in expired or works again: the account chips and the queue
        // rows' chips change.
        self.statusProvider.changes
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.load() }
            }
            .store(in: &cancellables)

        // A project created, renamed, recolored, reordered or deleted
        // (ignored while the flag is OFF: `loadProjects` checks it).
        notificationCenter.publisher(for: .projectsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.loadProjects() }
            }
            .store(in: &cancellables)

        // Remote Config changed a flag: items, sections and "Add Account"
        // rows follow in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                self.readFeatureFlags()
                Task { await self.load() }
            }
            .store(in: &cancellables)
    }

    /// The flag-driven items. Turning `projects` OFF drops the project rows
    /// at once; the provider sections follow on the next `load()`.
    private func readFeatureFlags() {
        uiState.showsAuthenticator = featureFlags.isEnabled(.authenticator)
        uiState.showsProjects = featureFlags.isEnabled(.projects)
        uiState.showsToday = featureFlags.isEnabled(.today)
        if !uiState.showsProjects, !uiState.projects.isEmpty {
            uiState.projects = []
        }
    }

    @discardableResult
    func load() async -> Bool {
        let accounts: [AccountModel]
        var succeeded = true
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[RootSidebar] Failed to load accounts: \(error.localizedDescription)")
            accounts = []
            succeeded = false
        }
        uiState.providerSections = Self.sections(from: accounts, featureFlags: featureFlags)
        uiState.accountStatuses = statusProvider.statuses(for: accounts)

        var counts: [RootReleaseQueue: Int] = [:]
        for (queue, widget) in queueWidgets {
            await widget.load()
            counts[queue] = queueCounter(widget)
        }
        uiState.queueCounts = counts
        await loadProjects()
        uiState.hasLoaded = true
        return succeeded
    }

    /// The Projects section's rows (none with the flag OFF). A failed read
    /// keeps the rows already shown.
    func loadProjects() async {
        guard uiState.showsProjects else { return }
        do {
            uiState.projects = try await projectStore.projects().map {
                RootSidebarProject(id: $0.id, name: $0.name, color: $0.colorKey)
            }
        } catch {
            Log.print.error("[RootSidebar] Failed to load projects: \(error.localizedDescription)")
        }
    }

    func refresh(_ queue: RootReleaseQueue) async {
        let succeeded = await load()
        analytics.track(.action(.refresh, on: queue.analyticsScreen, result: succeeded ? .success : .failure))
    }

    func account(id: String) -> AccountModel? {
        uiState.providerSections.lazy.flatMap(\.accounts).first { $0.id == id }
    }

    func widget(for queue: RootReleaseQueue) -> any HomeWidget {
        // Every queue gets a widget in `init`.
        queueWidgets[queue] ?? HomeWidgetRegistry.make(
            for: HomeWidgetConfiguration(kind: queue.widgetKind),
            storage: storage
        )
    }

    // MARK: - Helpers

    /// One section per store that shows (`FeatureFlags.showsProvider`): new
    /// accounts allowed, or at least one stored. With `googlePlayAccounts` OFF
    /// a stored Google Play account keeps its section, without "Add Account";
    /// no stored one, no section.
    nonisolated static func sections(from accounts: [AccountModel], featureFlags: FeatureFlags = .shared) -> [RootSidebarProviderSection] {
        let normalized = accounts.map { account -> AccountModel in
            var account = account
            account.fillMissingRules()
            return account
        }
        return providerOrder
            .filter { featureFlags.showsProvider($0, accounts: normalized) }
            .map { provider in
                RootSidebarProviderSection(
                    provider: provider,
                    accounts: normalized
                        .filter { $0.providerType == provider }
                        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                    canAddAccounts: featureFlags.canAddAccounts(of: provider)
                )
            }
    }

    private static func entryCount(_ widget: any HomeWidget) -> Int {
        switch widget {
        case let widget as InReviewWidget:        return widget.entries.count
        case let widget as AwaitingReleaseWidget: return widget.entries.count
        default:                                  return 0
        }
    }

    private static var syncFinished: AnyPublisher<Void, Never> {
        SyncService.shared.$state
            .map(\.lastSyncedAt)
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()
    }
}
