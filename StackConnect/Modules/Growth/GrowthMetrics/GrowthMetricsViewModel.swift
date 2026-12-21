import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Protocol

@MainActor
protocol GrowthMetricsViewModelProtocol: ObservableObject {
    var uiState: GrowthMetricsUiState { get set }
    /// Cached series first, then the service's.
    func load() async
    /// Pull-to-refresh, tracked with its outcome.
    func refresh() async
    /// The primary action of `uiState.googleAccessPrompt`, then a reload.
    func resolveGoogleAccess() async
}

// MARK: - UiState

struct GrowthMetricsUiState {
    let project: GrowthProject
    var account: AccountModel
    var series: [MetricSeries] = []
    var isLoading = false
    var showSyncToast = false
    var error: String?
    var toastMessage: ToastMessage?
    /// When the service's analytics API is disabled: where to enable it.
    var apiActivationURL: String?
    /// Google's 403 `PERMISSION_DENIED` (Firebase): where access is granted
    /// and what to ask an admin for (`StackFirebaseErrorActions`).
    var accessRequest: FirebaseAccessRequest?
    /// Technical lines of the last failed call, for the Share Error report.
    var errorDetails: [String] = []
    /// The last failure's category, for `error_shown`.
    var errorCategory: AnalyticsErrorCategory?
    var googleAccessPrompt: GoogleAccessPrompt?

    /// The active-users series of `interval`, if any.
    func activeUsers(_ interval: MetricInterval) -> MetricSeries? {
        series.first { $0.metric == .activeUsers && $0.interval == interval }
    }

    /// The latest value of the active-users series of `interval`.
    func latestActiveUsers(_ interval: MetricInterval) -> Int {
        Int(activeUsers(interval)?.points.max { $0.date < $1.date }?.value ?? 0)
    }

    var hasPoints: Bool {
        series.contains { !$0.points.isEmpty }
    }
}

// MARK: - Implementation

@MainActor
final class GrowthMetricsViewModel: GrowthMetricsViewModelProtocol {

    @Published var uiState: GrowthMetricsUiState

    private let analytics: AnalyticsTracking
    private let adapter: (any GrowthServiceAdapter)?
    private let repository: GrowthRepository
    private let googleAccess: GoogleAccessRecovery
    private let keychain: KeyStorable
    private let googleAuth: any GoogleAuthServicing

    init(
        project: GrowthProject,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        adapterFactory: (any GrowthAdapterMaking)? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        let factory = adapterFactory ?? LiveGrowthAdapterFactory(keychain: keychain, googleAuth: googleAuth)
        self.adapter = factory.makeAdapter(for: account)
        self.uiState = GrowthMetricsUiState(project: project, account: account)
        self.analytics = analytics
        self.repository = GrowthRepository(storage: storage ?? SwiftDataStorable.shared)
        self.googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth, sensitiveScopes: GoogleSensitiveScopePolicy(featureFlags: featureFlags), analytics: analytics, screen: .growthMetrics)
        self.keychain = keychain
        self.googleAuth = googleAuth
    }

    func load() async {
        do {
            uiState.series = try await repository.metrics(for: uiState.project)
        } catch {
            Log.print.error("[GrowthMetrics] Cache read failed: \(error.localizedDescription)")
        }
        await sync()
    }

    func refresh() async {
        let succeeded = await sync()
        analytics.track(.action(.refresh, on: .growthMetrics, result: succeeded ? .success : .failure))
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt, !prompt.isWorking else { return }
        guard await googleAccess.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await sync()
    }

    @discardableResult
    private func sync() async -> Bool {
        uiState.error = nil
        uiState.apiActivationURL = nil
        uiState.accessRequest = nil
        uiState.errorDetails = []
        uiState.errorCategory = nil

        // Google sign-in without the Analytics scope: explain and ask first.
        uiState.googleAccessPrompt = googleAccess.promptBeforeLoading(.analytics)
        guard uiState.googleAccessPrompt == nil else { return false }

        let hasCache = uiState.hasPoints
        if hasCache { uiState.showSyncToast = true } else { uiState.isLoading = true }
        defer {
            uiState.isLoading = false
            uiState.showSyncToast = false
        }

        guard let metrics = adapter?.metrics else {
            fail(String(localized: "No credentials found for this account."))
            return false
        }
        do {
            let series = try await metrics.fetchMetrics(for: uiState.project, days: GrowthAccountSync.metricsDays)
            uiState.series = series
            try await repository.saveMetrics(series, projectId: uiState.project.id, scope: GrowthScope(account: uiState.account))
            return true
        } catch {
            handle(error)
            return false
        }
    }

    private func handle(_ error: Error) {
        Log.print.error("[GrowthMetrics] Load failed: \(error.localizedDescription)")
        uiState.errorCategory = AnalyticsErrorCategory(connectionError: error)
        uiState.errorDetails = FirebaseErrorDetails.lines(for: error)
        if let prompt = googleAccess.prompt(for: error, feature: .analytics) {
            uiState.googleAccessPrompt = prompt
            return
        }
        if case GrowthAdapterError.noMetricsSource = error {
            fail(String(localized: "No Google Analytics property linked to this project."))
            return
        }
        if let message = googleAccess.unavailableMessage(for: error) {
            fail(message)
            return
        }
        if uiState.project.origin.provider == .firebase,
           let request = FirebaseAccessRequest.denied(
               error,
               projectId: uiState.project.origin.externalId,
               feature: .analytics,
               member: FirebaseAccessRequest.member(of: uiState.account, keychain: keychain, auth: googleAuth)
           ) {
            // Retry can't fix it: IAM / Google Analytics and "Ask an Admin".
            uiState.accessRequest = request
            fail(request.screenMessage)
            return
        }
        if case .requestFailure(_, let response?, _)? = error as? APIProviderFirebase.Error, response.isServiceDisabled {
            uiState.apiActivationURL = response.activationURL
            fail(String(localized: "The Google Analytics Data API is not enabled for this project. Enable it in the Google Cloud Console to view analytics."))
            return
        }
        fail(error.userFacingMessage)
    }

    /// Without cached points the error replaces the screen; over cached ones
    /// it is a toast and the cache stays.
    private func fail(_ message: String) {
        if uiState.hasPoints {
            uiState.toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
        } else {
            uiState.error = message
        }
    }
}
