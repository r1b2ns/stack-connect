import Foundation
import StackProtocols

// MARK: - Notifications

extension Notification.Name {
    /// Posted by the feedback detail after a delete; `object` is the feedback id.
    static let testFlightFeedbackDeleted = Notification.Name("StackConnect.testFlightFeedbackDeleted")
}

// MARK: - Analytics

extension BetaFeedbackKind {
    /// The list screen of this kind.
    var listScreen: AnalyticsScreen {
        switch self {
        case .crash:      return .testFlightCrashFeedback
        case .screenshot: return .testFlightScreenshotFeedback
        }
    }

    /// The detail screen of this kind.
    var detailScreen: AnalyticsScreen {
        switch self {
        case .crash:      return .testFlightCrashFeedbackDetail
        case .screenshot: return .testFlightScreenshotFeedbackDetail
        }
    }

    /// The TestFlight entry that opens the list.
    var entryButton: AnalyticsButton {
        switch self {
        case .crash:      return .crashFeedback
        case .screenshot: return .screenshotFeedback
        }
    }
}

// MARK: - Protocol

@MainActor
protocol TestFlightFeedbackViewModelProtocol: ObservableObject {
    var uiState: TestFlightFeedbackUiState { get set }
    func load() async
    func refresh() async
    func deleteFeedback(_ feedback: BetaFeedbackModel) async
    func remove(id: String)
    /// Shares a feedback like App Store Connect's "Download": crash →
    /// `crashlog.crash` + `feedback.json`, screenshot → images + `feedback.json`, zipped.
    func shareFeedback(_ feedback: BetaFeedbackModel) async
    /// The share sheet closed: its temp files are deleted.
    func shareDidFinish()
}

// MARK: - UiState

struct TestFlightFeedbackUiState {
    let kind: BetaFeedbackKind
    let appId: String
    let account: AccountModel
    /// Newest first (the API's order).
    var items: [BetaFeedbackModel] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?
    /// App Store Connect doesn't offer tester feedback to this account
    /// (capability missing or the endpoint answered 404).
    var isUnavailable = false
    var searchQuery = ""
    var confirmDelete: BetaFeedbackModel?
    var isDeleting = false
    var deleteError: String?
    var toastMessage: ToastMessage?
    /// The feedback whose share export is being built.
    var preparingShareId: String?
    /// The prepared export on the share sheet.
    var shareItem: BetaFeedbackShareItem?
    var shareError: String?

    var isPreparingShare: Bool { preparingShareId != nil }

    var isSearching: Bool { StackSearch.isActive(searchQuery) }

    /// `items` matching `searchQuery` on tester, email, comment, device, OS or build.
    var filteredItems: [BetaFeedbackModel] {
        StackSearch.filter(items, query: searchQuery) { $0.searchableFields }
    }

    /// Swipe to delete is offered only to accounts that may delete TestFlight data.
    var canDelete: Bool { account.canDelete(.testFlight) }
}

// MARK: - Implementation

/// A TestFlight feedback list (crashes or screenshots), newest first, with
/// search, pull to refresh and delete.
@MainActor
final class TestFlightFeedbackViewModel: TestFlightFeedbackViewModelProtocol {

    typealias ConnectionFactory = (AppleCredentials) -> any AppleBetaFeedbackConnecting

    /// How many feedback items are read (the core pages internally).
    nonisolated static let fetchLimit = 200

    @Published var uiState: TestFlightFeedbackUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let connectionFactory: ConnectionFactory
    private let exporter: BetaFeedbackExporter
    private let now: () -> Date
    private var loadGeneration = 0

    init(
        kind: BetaFeedbackKind,
        appId: String,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        connectionFactory: @escaping ConnectionFactory = { AppleAccountConnection(credentials: $0) },
        exporter: BetaFeedbackExporter = BetaFeedbackExporter(),
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = TestFlightFeedbackUiState(kind: kind, appId: appId, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.connectionFactory = connectionFactory
        self.exporter = exporter
        self.now = now
    }

    func load() async {
        _ = await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        let succeeded = await performLoad()
        analytics.track(.action(.refresh, on: uiState.kind.listScreen, result: succeeded ? .success : .failure))
    }

    private func performLoad() async -> Bool {
        loadGeneration += 1
        let generation = loadGeneration
        uiState.isLoading = true
        uiState.error = nil

        guard let connection = createConnection() else {
            uiState.error = String(localized: "No credentials found for this account")
            uiState.isLoading = false
            uiState.hasLoaded = true
            return false
        }

        do {
            let items = try await connection.fetchBetaFeedback(
                kind: uiState.kind,
                appId: uiState.appId,
                limit: Self.fetchLimit
            )
            guard generation == loadGeneration else { return true }
            uiState.items = items.sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
            uiState.isUnavailable = false
            uiState.isLoading = false
            uiState.hasLoaded = true
            Log.print.info("[TestFlightFeedback] Loaded \(items.count) \(self.uiState.kind.rawValue) feedback")
            return true
        } catch {
            guard generation == loadGeneration else { return false }
            if BetaFeedbackModel.isUnavailableError(error) {
                uiState.isUnavailable = true
                uiState.items = []
            } else {
                uiState.error = error.userFacingMessage
            }
            uiState.isLoading = false
            uiState.hasLoaded = true
            Log.print.error("[TestFlightFeedback] Load failed: \(error.localizedDescription)")
            return false
        }
    }

    func deleteFeedback(_ feedback: BetaFeedbackModel) async {
        let screen = uiState.kind.listScreen
        analytics.track(.buttonTap(.confirmDelete, on: screen))
        uiState.isDeleting = true
        uiState.deleteError = nil
        defer { uiState.isDeleting = false }

        guard let connection = createConnection() else {
            analytics.track(.action(.deleteBetaFeedback, on: screen, result: .failure))
            return
        }
        do {
            try await connection.deleteBetaFeedback(feedback)
            remove(id: feedback.id)
            analytics.track(.action(.deleteBetaFeedback, on: screen, result: .success))
        } catch {
            uiState.deleteError = error.userFacingMessage
            analytics.track(.action(.deleteBetaFeedback, on: screen, result: .failure))
            Log.print.error("[TestFlightFeedback] Delete failed: \(error.localizedDescription)")
        }
    }

    /// Drops a deleted feedback from the list (deleted here or from its
    /// detail) and confirms it with a toast.
    func remove(id: String) {
        guard uiState.items.contains(where: { $0.id == id }) else { return }
        uiState.items.removeAll { $0.id == id }
        uiState.toastMessage = ToastMessage(String(localized: "Feedback deleted", comment: "TestFlight feedback: toast after a tester feedback was deleted."), icon: "trash")
    }

    // MARK: Share

    func shareFeedback(_ feedback: BetaFeedbackModel) async {
        guard !uiState.isPreparingShare else { return }
        let screen = uiState.kind.listScreen
        let isCrash = feedback.kind == .crash
        let action: AnalyticsAction = isCrash ? .shareCrashFeedback : .shareFeedbackScreenshots
        let parameters: [String: AnalyticsValue] = isCrash ? [:] : [AnalyticsParameterKey.count: .int(feedback.screenshots.count)]
        analytics.track(.buttonTap(isCrash ? .shareLogs : .shareAll, on: screen))
        uiState.shareError = nil

        guard let connection = createConnection() else {
            uiState.shareError = String(localized: "No credentials found for this account")
            analytics.track(.action(action, on: screen, result: .failure, parameters: parameters))
            return
        }

        uiState.preparingShareId = feedback.id
        defer { uiState.preparingShareId = nil }

        do {
            let result: BetaFeedbackExport
            if isCrash {
                result = try await exporter.exportCrash(feedback, crashLog: nil, connection: connection)
            } else {
                result = try await exporter.exportScreenshots(feedback, appId: uiState.appId, connection: connection, now: now())
            }
            // Keep the fresh screenshot URLs of a refetched feedback.
            if result.feedback != feedback, let index = uiState.items.firstIndex(where: { $0.id == feedback.id }) {
                uiState.items[index] = result.feedback
            }
            shareDidFinish()
            uiState.shareItem = BetaFeedbackShareItem(result)
            analytics.track(.action(action, on: screen, result: .success, parameters: parameters))
            Log.print.info("[TestFlightFeedback] Prepared \(result.fileURL.lastPathComponent) to share")
        } catch {
            uiState.shareError = error.userFacingMessage
            analytics.track(.action(action, on: screen, result: .failure, parameters: parameters))
            Log.print.error("[TestFlightFeedback] Share failed: \(error.localizedDescription)")
        }
    }

    func shareDidFinish() {
        uiState.shareItem?.cleanUp()
        uiState.shareItem = nil
    }

    private func createConnection() -> (any AppleBetaFeedbackConnecting)? {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            return nil
        }
        return connectionFactory(credentials)
    }
}
