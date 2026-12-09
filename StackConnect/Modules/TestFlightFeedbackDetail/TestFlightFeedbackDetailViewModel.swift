import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol TestFlightFeedbackDetailViewModelProtocol: ObservableObject {
    var uiState: TestFlightFeedbackDetailUiState { get set }
    func loadCrashLog() async
    func reloadIfScreenshotsExpired() async
    func delete() async
    func trackCrashLogCopied()
}

// MARK: - UiState

/// Where the crash log of a crash feedback stands. It is loaded on demand.
enum CrashLogState: Equatable {
    case notLoaded
    case loading
    case loaded(String)
    /// The feedback has no crash log.
    case empty
    case failed(String)
}

struct TestFlightFeedbackDetailUiState {
    var feedback: BetaFeedbackModel
    let appId: String
    let account: AccountModel
    var crashLog: CrashLogState = .notLoaded
    /// Fetching the feedback again because its screenshot URLs expired.
    var isReloading = false
    /// Set once the reload ran, so an URL that is still expired never loops.
    var didReloadExpiredScreenshots = false
    var confirmDelete: BetaFeedbackModel?
    var isDeleting = false
    var deleteError: String?
    /// Set after a successful delete: the view goes back.
    var didDelete = false
    var toastMessage: ToastMessage?

    var canDelete: Bool { account.canDelete(.testFlight) }
    var screen: AnalyticsScreen { feedback.kind.detailScreen }
}

// MARK: - Implementation

/// One TestFlight feedback: its facts, the screenshots (refetched when their
/// signed URLs expired) or the crash log (loaded on demand), and delete.
@MainActor
final class TestFlightFeedbackDetailViewModel: TestFlightFeedbackDetailViewModelProtocol {

    typealias ConnectionFactory = (AppleCredentials) -> any AppleBetaFeedbackConnecting

    @Published var uiState: TestFlightFeedbackDetailUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let connectionFactory: ConnectionFactory
    private let now: () -> Date

    init(
        feedback: BetaFeedbackModel,
        appId: String,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        connectionFactory: @escaping ConnectionFactory = { AppleAccountConnection(credentials: $0) },
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = TestFlightFeedbackDetailUiState(feedback: feedback, appId: appId, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.connectionFactory = connectionFactory
        self.now = now
    }

    // MARK: Crash log

    func loadCrashLog() async {
        guard uiState.feedback.kind == .crash, uiState.crashLog != .loading else { return }
        analytics.track(.buttonTap(.loadCrashLog, on: uiState.screen))
        uiState.crashLog = .loading

        guard let connection = createConnection() else {
            uiState.crashLog = .failed(String(localized: "No credentials found for this account"))
            analytics.track(.action(.loadCrashLog, on: uiState.screen, result: .failure))
            return
        }
        do {
            let log = try await connection.fetchCrashLog(feedbackId: uiState.feedback.id)
            if let log, !log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                uiState.crashLog = .loaded(log)
            } else {
                uiState.crashLog = .empty
            }
            analytics.track(.action(.loadCrashLog, on: uiState.screen, result: .success))
        } catch {
            uiState.crashLog = .failed(error.userFacingMessage)
            analytics.track(.action(.loadCrashLog, on: uiState.screen, result: .failure))
            Log.print.error("[TestFlightFeedbackDetail] Crash log failed: \(error.localizedDescription)")
        }
    }

    func trackCrashLogCopied() {
        analytics.track(.buttonTap(.copy, on: uiState.screen))
        uiState.toastMessage = ToastMessage(String(localized: "Crash log copied", comment: "TestFlight feedback: toast after copying a crash log."), icon: "doc.on.doc")
    }

    // MARK: Screenshots

    /// Screenshot URLs are signed and expire: when one is past its
    /// `expirationDate`, the feedback is fetched again (once) for fresh URLs.
    func reloadIfScreenshotsExpired() async {
        let feedback = uiState.feedback
        guard feedback.kind == .screenshot,
              !uiState.didReloadExpiredScreenshots,
              !uiState.isReloading,
              feedback.hasExpiredScreenshots(now: now()),
              let connection = createConnection() else { return }

        uiState.isReloading = true
        uiState.didReloadExpiredScreenshots = true
        defer { uiState.isReloading = false }

        do {
            let items = try await connection.fetchBetaFeedback(
                kind: .screenshot,
                appId: uiState.appId,
                limit: TestFlightFeedbackViewModel.fetchLimit
            )
            if let fresh = items.first(where: { $0.id == feedback.id }) {
                uiState.feedback = fresh
                Log.print.info("[TestFlightFeedbackDetail] Reloaded expired screenshots of \(feedback.id)")
            } else {
                Log.print.info("[TestFlightFeedbackDetail] Feedback \(feedback.id) is gone after reload")
            }
        } catch {
            Log.print.error("[TestFlightFeedbackDetail] Screenshot reload failed: \(error.localizedDescription)")
        }
    }

    // MARK: Delete

    func delete() async {
        let screen = uiState.screen
        analytics.track(.buttonTap(.confirmDelete, on: screen))
        uiState.isDeleting = true
        uiState.deleteError = nil
        defer { uiState.isDeleting = false }

        guard let connection = createConnection() else {
            analytics.track(.action(.deleteBetaFeedback, on: screen, result: .failure))
            return
        }
        do {
            try await connection.deleteBetaFeedback(uiState.feedback)
            analytics.track(.action(.deleteBetaFeedback, on: screen, result: .success))
            NotificationCenter.default.post(name: .testFlightFeedbackDeleted, object: uiState.feedback.id)
            uiState.didDelete = true
        } catch {
            uiState.deleteError = error.userFacingMessage
            analytics.track(.action(.deleteBetaFeedback, on: screen, result: .failure))
            Log.print.error("[TestFlightFeedbackDetail] Delete failed: \(error.localizedDescription)")
        }
    }

    private func createConnection() -> (any AppleBetaFeedbackConnecting)? {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            return nil
        }
        return connectionFactory(credentials)
    }
}
