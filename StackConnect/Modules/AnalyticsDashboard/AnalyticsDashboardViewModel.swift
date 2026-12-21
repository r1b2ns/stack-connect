import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AnalyticsDashboardViewModelProtocol: ObservableObject {
    var uiState: AnalyticsDashboardUiState { get set }
    func load() async
    func refresh() async
    /// The primary action of `uiState.googleAccessPrompt` ("Grant access" or
    /// "Sign in again"), then a reload once resolved.
    func resolveGoogleAccess() async
}

// MARK: - UiState

struct AnalyticsDashboardUiState {
    var project: FirebaseProjectModel
    var account: AccountModel
    var isLoading = false
    var error: String?

    /// When the Analytics Data API is disabled, this contains the activation URL.
    var apiActivationURL: String?
    /// Google's 403 `PERMISSION_DENIED`: where access is granted and what to
    /// ask an admin for (`StackFirebaseErrorActions`).
    var accessRequest: FirebaseAccessRequest?
    /// Technical lines of the last failed call, for the Share Error report.
    var errorDetails: [String] = []
    /// The last failure's category, for `error_shown`.
    var errorCategory: AnalyticsErrorCategory?

    /// Points for the "User activity over time" chart
    var chartPoints: [ActiveUsersPoint] = []

    /// Latest summary values
    var currentDAU: Int = 0
    var currentWAU: Int = 0
    var currentMAU: Int = 0

    /// New users, engagement time and revenue; `nil` = no data.
    var keyMetrics: AnalyticsKeyMetrics?
    /// Ratio 0…1; `nil` = no data.
    var crashFreeUsersRate: Double?
    var topEvents: [AnalyticsRankedItem] = []
    var keyEvents: [AnalyticsRankedItem] = []
    var retention: [AnalyticsCohort] = []
    var countries: [AnalyticsRankedItem] = []
    var platforms: [AnalyticsRankedItem] = []
    var appVersions: [AnalyticsRankedItem] = []
    var acquisition: [AnalyticsRankedItem] = []
    /// Users in the last 30 minutes; `nil` = no data.
    var realtime: AnalyticsRealtime?

    /// The linked GA4 property ID (numeric string)
    var propertyId: String?
    var propertyDisplayName: String?

    /// Set instead of loading for a Google sign-in account that hasn't granted
    /// the Analytics scope, or whose sign-in expired (`GoogleAccessRecovery`).
    var googleAccessPrompt: GoogleAccessPrompt?
}

// MARK: - Implementation

@MainActor
final class AnalyticsDashboardViewModel: AnalyticsDashboardViewModelProtocol {

    @Published var uiState: AnalyticsDashboardUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let googleAuth: any GoogleAuthServicing
    private let googleAccess: GoogleAccessRecovery
    /// Injected in tests; `nil` = built per load from the account's credentials.
    private let service: (any AnalyticsDashboardServicing)?
    /// Receives each loaded dashboard's widget numbers (Firebase Analytics
    /// widgets); `nil` ⇒ the app's snapshot, resolved on first use.
    private let widgetRecorderOverride: FirebaseAnalyticsWidgetRecording?

    init(
        project: FirebaseProjectModel,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        service: (any AnalyticsDashboardServicing)? = nil,
        widgetRecorder: FirebaseAnalyticsWidgetRecording? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        self.uiState = AnalyticsDashboardUiState(project: project, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.service = service
        self.widgetRecorderOverride = widgetRecorder
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.googleAuth = googleAuth
        self.googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth, sensitiveScopes: GoogleSensitiveScopePolicy(featureFlags: featureFlags), analytics: analytics, screen: .analyticsDashboard)
    }

    // MARK: - Load

    func load() async {
        await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        await performLoad()
        let failed = uiState.error != nil || uiState.googleAccessPrompt != nil
        analytics.track(.action(.refresh, on: .analyticsDashboard, result: failed ? .failure : .success))
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt, !prompt.isWorking else { return }
        guard await googleAccess.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await performLoad()
    }

    private func performLoad() async {
        uiState.isLoading = true
        uiState.error = nil
        uiState.apiActivationURL = nil
        uiState.accessRequest = nil
        uiState.errorDetails = []
        uiState.errorCategory = nil

        // Google sign-in without the Analytics scope: explain and ask first,
        // never call the API for a certain 403 (plan G3).
        uiState.googleAccessPrompt = googleAccess.promptBeforeLoading(.analytics)
        guard uiState.googleAccessPrompt == nil else {
            uiState.isLoading = false
            return
        }

        guard let service = makeService() else {
            uiState.error = String(localized: "No credentials found for this account.")
            uiState.isLoading = false
            return
        }

        do {
            let snapshot = try await service.fetchDashboard(projectId: uiState.project.projectId)
            apply(snapshot)
            // The widgets reuse what was just fetched (no extra request).
            await widgetRecorder.record(snapshot.widgetSummary, projectId: uiState.project.projectId,
                                        displayName: uiState.project.displayName, account: uiState.account)
        } catch AnalyticsDashboardServiceError.noPropertyLinked {
            uiState.error = String(localized: "No Google Analytics property linked to this project.")
        } catch {
            uiState.errorCategory = AnalyticsErrorCategory(connectionError: error)
            uiState.errorDetails = FirebaseErrorDetails.lines(for: error)
            if let prompt = googleAccess.prompt(for: error, feature: .analytics) {
                uiState.googleAccessPrompt = prompt
                Log.print.error("[Analytics] Load failed: \(error.localizedDescription)")
            } else if let apiError = error as? APIProviderFirebase.Error {
                handleAPIError(apiError)
            } else {
                uiState.error = error.userFacingMessage
                Log.print.error("[Analytics] Load failed: \(error.localizedDescription)")
            }
        }

        uiState.isLoading = false
    }

    // MARK: - Error Handling

    private func handleAPIError(_ apiError: APIProviderFirebase.Error) {
        if let message = googleAccess.unavailableMessage(for: apiError) {
            // StackConnect's own project: no activation link (logged by the recovery).
            uiState.apiActivationURL = nil
            uiState.error = message
            return
        }
        if let request = FirebaseAccessRequest.denied(
            apiError,
            projectId: uiState.project.projectId,
            feature: .analytics,
            member: FirebaseAccessRequest.member(of: uiState.account, keychain: keychain, auth: googleAuth)
        ) {
            // Retry can't fix it: the screen offers IAM / Google Analytics
            // and an "Ask an Admin" request instead of Google's raw text.
            uiState.accessRequest = request
            uiState.error = request.screenMessage
            Log.print.error("[Analytics] Permission denied: \(apiError.localizedDescription)")
            return
        }
        switch apiError {
        case .requestFailure(_, let errorResponse, _):
            if let errorResponse, errorResponse.isServiceDisabled {
                uiState.apiActivationURL = errorResponse.activationURL
                uiState.error = String(localized: "The Google Analytics Data API is not enabled for this project. Enable it in the Google Cloud Console to view analytics.")
            } else {
                uiState.error = apiError.userFacingMessage
            }
        default:
            uiState.error = apiError.userFacingMessage
        }
        Log.print.error("[Analytics] API error: \(apiError.localizedDescription)")
    }

    // MARK: - Private

    private func apply(_ snapshot: AnalyticsDashboardSnapshot) {
        uiState.propertyId = snapshot.propertyId
        uiState.propertyDisplayName = snapshot.propertyDisplayName
        uiState.chartPoints = snapshot.activeUsers.points
        uiState.currentDAU = snapshot.activeUsers.currentDAU
        uiState.currentWAU = snapshot.activeUsers.currentWAU
        uiState.currentMAU = snapshot.activeUsers.currentMAU
        uiState.keyMetrics = snapshot.keyMetrics
        uiState.crashFreeUsersRate = snapshot.crashFreeUsersRate
        uiState.topEvents = snapshot.topEvents
        uiState.keyEvents = snapshot.keyEvents
        uiState.retention = snapshot.retention
        uiState.countries = snapshot.countries
        uiState.platforms = snapshot.platforms
        uiState.appVersions = snapshot.appVersions
        uiState.acquisition = snapshot.acquisition
        uiState.realtime = snapshot.realtime
    }

    private lazy var widgetRecorder: FirebaseAnalyticsWidgetRecording = widgetRecorderOverride
        ?? FirebaseAnalyticsWidgetRefresher(keychain: keychain, googleAuth: googleAuth)

    private func makeService() -> (any AnalyticsDashboardServicing)? {
        if let service { return service }
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else { return nil }
        let provider = BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
        return provider.map { AnalyticsDashboardService(provider: $0) }
    }
}
