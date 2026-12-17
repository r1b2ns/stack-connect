import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol DeliveryTrackerViewModelProtocol: ObservableObject {
    var uiState: DeliveryTrackerUiState { get }
    /// Reads the delivery again from stored data, the run's jobs (the CI
    /// stage's current job) and what the store links need. Tracks
    /// `delivery_opened` once.
    func load() async
    /// Pull to refresh: `load()`, tracked.
    func refresh() async
}

// MARK: - UiState

/// The CI run's jobs, loaded on demand (never stored).
enum DeliveryTrackerJobsState: Equatable {
    case idle
    case loading
    case loaded([CodePipelineJob])
    case failed(String)
}

struct DeliveryTrackerUiState {
    var delivery: Delivery
    /// The code host account of the run.
    let account: AccountModel
    var jobs: DeliveryTrackerJobsState = .idle
    /// The store accounts of the targets, by id (TestFlight's build detail
    /// needs the App Store account; Play Console's link its developer id).
    var targetAccounts: [String: AccountModel] = [:]
    /// "2 groups · 24 testers" of the TestFlight target, when known.
    var testers: TestFlightSummary?
    var hasLoaded = false

    init(delivery: Delivery, account: AccountModel) {
        self.delivery = delivery
        self.account = account
    }

    /// The job running now, else the one that failed the run, else the last
    /// one.
    var currentJob: CodePipelineJob? {
        guard case .loaded(let jobs) = jobs else { return nil }
        return jobs.first { $0.state == .running } ?? jobs.first { $0.status == .failed } ?? jobs.last
    }

    var shortSHA: String? {
        delivery.run.commitSHA.map { String($0.prefix(7)) }
    }

    /// The run's page, else the repository's ("Open in …").
    var hostURL: URL? {
        CodeHostWebURL.sanitized(delivery.run.webURL) ?? CodeHostWebURL.sanitized(delivery.repository.webURL)
    }

    /// The ready TestFlight target whose build "Open in TestFlight" opens,
    /// with its App Store account.
    var testFlightBuild: (target: DeliveryTarget, account: AccountModel)? {
        guard delivery.state == .ready,
              let target = delivery.targets.first(where: { $0.store == .testFlight }),
              let account = targetAccounts[target.app.accountId] else { return nil }
        return (target, account)
    }

    /// Play Console: the developer's app list when its id is known, else
    /// the console's home. An app's own page
    /// (`…/developers/{developerId}/app/{appId}/app-dashboard`) needs the
    /// console's internal numeric app id, which neither the Android
    /// Publisher API nor anything the app stores carries (only the package
    /// name), so the app list is as close as a link can get.
    var playConsoleURL: URL? {
        guard let target = delivery.targets.first(where: { $0.store == .googlePlay }) else { return nil }
        if let developerId = targetAccounts[target.app.accountId]?.googlePlayDeveloperId, !developerId.isEmpty,
           developerId.allSatisfy(\.isNumber) {
            return URL(string: "https://play.google.com/console/u/0/developers/\(developerId)/app-list")
        }
        return URL(string: "https://play.google.com/console")
    }

    /// The release's console page, else the project's App Distribution.
    var firebaseURL: URL? {
        guard let target = delivery.targets.first(where: { $0.store == .appDistribution }) else { return nil }
        if let url = target.build.consoleURL { return url }
        guard let projectId = target.app.firebaseProjectId,
              let encoded = projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://console.firebase.google.com/project/\(encoded)/appdistribution")
    }
}

// MARK: - Implementation

/// One delivery (plan `today.md` §7, prototype board 9), read only (§11
/// default 4): its five stages with times and statuses, how they were
/// linked, and where to open it.
@MainActor
final class DeliveryTrackerViewModel: DeliveryTrackerViewModelProtocol {

    @Published private(set) var uiState: DeliveryTrackerUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let featureFlags: FeatureFlags
    private let now: () -> Date
    private var trackedOpening = false
    /// Sends a live GitHub run's jobs to the relay for its CI Live Activity.
    private let jobsReporter: (any CIRunJobsReporting)?

    init(
        delivery: Delivery,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        now: @escaping () -> Date = Date.init,
        jobsReporter: (any CIRunJobsReporting)? = nil
    ) {
        uiState = DeliveryTrackerUiState(delivery: delivery, account: account)
        self.jobsReporter = jobsReporter
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.featureFlags = featureFlags
        self.now = now
    }

    func load() async {
        await reloadDelivery()
        trackOpeningOnce()
        await loadTargetAccounts()
        await loadJobs()
        uiState.hasLoaded = true
    }

    func refresh() async {
        await load()
        let failed: Bool
        if case .failed = uiState.jobs { failed = true } else { failed = false }
        analytics.track(.action(.refresh, on: .deliveryTracker, result: failed ? .failure : .success))
    }

    // MARK: Loading

    /// The delivery as the stored data holds it now (a sync or the live
    /// refresh may have moved it on); kept as opened when it left the data.
    private func reloadDelivery() async {
        let id = uiState.delivery.id
        let loader = DeliveryDataLoader(storage: storage, featureFlags: featureFlags)
        if let fresh = await loader.deliveries(now: now()).first(where: { $0.id == id }) {
            uiState.delivery = fresh
        }
    }

    private func trackOpeningOnce() {
        guard !trackedOpening else { return }
        trackedOpening = true
        let delivery = uiState.delivery
        analytics.track(.action(.deliveryOpened, on: .deliveryTracker, parameters: [
            AnalyticsParameterKey.kind: .string(delivery.store?.analyticsValue ?? "mixed"),
            AnalyticsParameterKey.state: .string(delivery.state.analyticsValue)
        ]))
    }

    private func loadTargetAccounts() async {
        var accounts: [String: AccountModel] = [:]
        for accountId in Set(uiState.delivery.targets.map(\.app.accountId)) {
            if var account = try? await storage.fetch(AccountModel.self, id: accountId) {
                account.fillMissingRules()
                accounts[accountId] = account
            }
        }
        uiState.targetAccounts = accounts
        if let target = uiState.delivery.targets.first(where: { $0.store == .testFlight }) {
            let key = ServiceSnapshotKey.testFlight(accountId: target.app.accountId, appId: target.app.appId)
            uiState.testers = await ServiceSnapshotCache<TestFlightSummary>(storage: storage).load(key: key)?.value
        }
    }

    /// The run's jobs: the CI stage names the current (or failing) job.
    private func loadJobs() async {
        guard let provider = providers.makeProvider(for: uiState.account, keychain: keychain) else {
            uiState.jobs = .failed(String(localized: "No credentials found for this account."))
            return
        }
        if case .loaded = uiState.jobs {} else { uiState.jobs = .loading }
        do {
            let jobs = try await provider.pipelineJobs(of: uiState.delivery.run, in: uiState.delivery.repository)
            uiState.jobs = .loaded(jobs)
            (jobsReporter ?? CIRunJobsReporter.shared).report(jobs: jobs, of: uiState.delivery.run, in: uiState.delivery.repository,
                                                              accountId: uiState.account.id)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[DeliveryTracker] Jobs failed: \(codeHostError.category, privacy: .public)")
            uiState.jobs = .failed(codeHostError.message(host: uiState.delivery.repository.host))
        }
    }
}
