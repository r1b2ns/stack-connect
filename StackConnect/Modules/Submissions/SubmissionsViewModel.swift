import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SubmissionsViewModelProtocol: ObservableObject {
    var uiState: SubmissionsUiState { get set }
    func load() async
    func refresh() async
    func discard(_ submission: ReviewSubmissionModel) async
    func submit(_ submission: ReviewSubmissionModel) async
}

// MARK: - Pending confirmation

/// A destructive/edit action awaiting user confirmation. Mirrors the
/// `confirmAction` pattern used by `AppReviewDetailViewModel`.
enum SubmissionsPendingAction: Identifiable {
    case discard(ReviewSubmissionModel)
    case submit(ReviewSubmissionModel)

    var id: String {
        switch self {
        case .discard(let s): return "discard-\(s.id)"
        case .submit(let s):  return "submit-\(s.id)"
        }
    }

    var submission: ReviewSubmissionModel {
        switch self {
        case .discard(let s): return s
        case .submit(let s):  return s
        }
    }

    var title: String {
        switch self {
        case .discard: return String(localized: "Discard Submission")
        case .submit:  return String(localized: "Submit for Review")
        }
    }

    var confirmLabel: String {
        switch self {
        case .discard: return String(localized: "Discard")
        case .submit:  return String(localized: "Submit")
        }
    }

    var isDestructive: Bool {
        switch self {
        case .discard: return true
        case .submit:  return false
        }
    }

    func message(version: String?) -> String {
        let v = version ?? "–"
        switch self {
        case .discard:
            return String(localized: "Are you sure you want to discard the submission for version \(v)? This frees one of Apple's \(AppStoreReviewLimits.concurrentSubmissions) concurrent review slots.")
        case .submit:
            return String(localized: "Are you sure you want to submit version \(v) for review?")
        }
    }
}

// MARK: - UiState

struct SubmissionsUiState {
    var appId: String
    var appName: String?
    var account: AccountModel
    var submissions: [ReviewSubmissionModel] = []
    var isLoading = false
    var error: String?
    /// Set when the core reports that an (empty) review submission can't be
    /// removed through the App Store Connect API — carries the actionable message
    /// so the View can present a dedicated "Can't remove via API" alert with an
    /// "Open App Store Connect" affordance instead of the generic error alert.
    var notRemovable: String?
    /// IDs of submissions with an in-flight discard/submit, so the row can show
    /// a spinner and disable further taps.
    var busyIds: Set<String> = []
    var toastMessage: ToastMessage?
    var pendingAction: SubmissionsPendingAction?
    /// Narrows the list by version, state or who submitted.
    var searchQuery = ""

    var isSearching: Bool { StackSearch.isActive(searchQuery) }

    /// `submissions` matching `searchQuery` on what the row shows.
    var filteredSubmissions: [ReviewSubmissionModel] {
        StackSearch.filter(submissions, query: searchQuery) { submission in
            [submission.versionString, submission.stateDisplayName, submission.submittedByName, submission.submittedByEmail]
        }
    }

    /// Apple's hard limit on concurrent (unfinished) review submissions per app.
    let concurrentLimit = AppStoreReviewLimits.concurrentSubmissions

    /// Unfinished drafts — the ones that can be submitted or discarded to free a slot.
    var drafts: [ReviewSubmissionModel] {
        submissions.filter { $0.state == "READY_FOR_REVIEW" }
    }

    /// How many submissions currently count against Apple's concurrency limit.
    ///
    /// Heuristic: everything that is not terminal counts. Apple only frees a slot
    /// once a submission reaches `COMPLETE`, so we treat any non-`COMPLETE` state
    /// (drafts, waiting, in-review, canceling, completing, unresolved issues) as
    /// occupying a slot. This intentionally over-counts rather than under-counts,
    /// so we warn the user before they hit the server-side 409.
    var concurrentCount: Int {
        submissions.filter { ($0.state ?? "") != "COMPLETE" }.count
    }

    var limitReached: Bool {
        concurrentCount >= concurrentLimit
    }
}

// MARK: - Implementation

@MainActor
final class SubmissionsViewModel: SubmissionsViewModelProtocol {

    @Published var uiState: SubmissionsUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    /// Injected service seam. When `nil`, a real `AppleAccountConnection` is
    /// resolved from keychain credentials on demand (see `resolveService`).
    private let injectedService: SubmissionsServicing?

    init(
        appId: String,
        appName: String?,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        service: SubmissionsServicing? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.uiState = SubmissionsUiState(
            appId: appId,
            appName: appName,
            account: account
        )
        self.keychain = keychain
        self.injectedService = service
        self.analytics = analytics
    }

    // MARK: - Service resolution

    /// Returns the injected service (tests) or builds a real connection from the
    /// account's stored credentials. Sets `uiState.error` and returns `nil` when
    /// no credentials are available.
    private func resolveService() -> SubmissionsServicing? {
        if let injectedService {
            return injectedService
        }
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            uiState.error = String(localized: "No credentials found for this account.")
            Log.print.error("[Submissions] No credentials for account \(self.uiState.account.id)")
            return nil
        }
        return AppleAccountConnection(credentials: credentials)
    }

    // MARK: - Load

    func load() async {
        _ = await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        let succeeded = await performLoad()
        analytics.track(.action(.refresh, on: .submissions, result: succeeded ? .success : .failure))
    }

    private func performLoad() async -> Bool {
        var succeeded = true
        uiState.isLoading = true
        uiState.error = nil

        guard let service = resolveService() else {
            uiState.isLoading = false
            return false
        }

        do {
            let submissions = try await service.fetchReviewSubmissions(appId: uiState.appId)
            uiState.submissions = Self.sorted(submissions)
            Log.print.info("[Submissions] Loaded \(self.uiState.submissions.count) submissions for \(self.uiState.appId)")
        } catch {
            succeeded = false
            uiState.error = error.userFacingMessage
            Log.print.error("[Submissions] Failed to load submissions: \(error.localizedDescription)")
        }

        uiState.isLoading = false
        return succeeded
    }

    // MARK: - Actions

    func discard(_ submission: ReviewSubmissionModel) async {
        uiState.busyIds.insert(submission.id)
        defer { uiState.busyIds.remove(submission.id) }

        guard let service = resolveService() else {
            analytics.track(.action(.discardSubmission, on: .submissions, result: .failure))
            return
        }

        do {
            try await service.discardReviewSubmission(id: submission.id)
            uiState.toastMessage = ToastMessage(String(localized: "Submission discarded"), icon: "trash.fill")
            Log.print.info("[Submissions] Discarded submission \(submission.id)")
            await load()
            analytics.track(.action(.discardSubmission, on: .submissions, result: .success))
        } catch {
            analytics.track(.action(.discardSubmission, on: .submissions, result: .failure))
            // An empty READY_FOR_REVIEW draft can't be removed via the API even
            // though its items (and thus the version) were freed. Surface the
            // actionable message in its own alert — not the generic error one —
            // and still reload so the freed version disappears from the list.
            if let message = AppleAPIErrorTranslator.submissionNotRemovableMessage(error) {
                uiState.notRemovable = message
                Log.print.info("[Submissions] Discard: submission \(submission.id) not removable via API")
                await load()
            } else {
                uiState.error = error.userFacingMessage
                Log.print.error("[Submissions] Discard failed: \(error.localizedDescription)")
            }
        }
    }

    func submit(_ submission: ReviewSubmissionModel) async {
        uiState.busyIds.insert(submission.id)
        defer { uiState.busyIds.remove(submission.id) }

        guard let service = resolveService() else {
            analytics.track(.action(.submitSubmission, on: .submissions, result: .failure))
            return
        }

        do {
            try await service.submitReviewSubmission(id: submission.id)
            uiState.toastMessage = ToastMessage(String(localized: "Submission submitted"), icon: "paperplane.fill")
            Log.print.info("[Submissions] Submitted submission \(submission.id)")
            await load()
            analytics.track(.action(.submitSubmission, on: .submissions, result: .success))
        } catch {
            analytics.track(.action(.submitSubmission, on: .submissions, result: .failure))
            // Defensive symmetry with discard(_:): submit doesn't normally throw
            // this, but if the core ever surfaces it here, route it to the
            // dedicated alert rather than showing a reflected error wrapper.
            if let message = AppleAPIErrorTranslator.submissionNotRemovableMessage(error) {
                uiState.notRemovable = message
                Log.print.info("[Submissions] Submit: submission \(submission.id) not removable via API")
                await load()
            } else {
                uiState.error = error.userFacingMessage
                Log.print.error("[Submissions] Submit failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Sorting

    /// Drafts first (they are the actionable ones), then newest-submitted first,
    /// with never-submitted entries (nil date) sinking to the bottom of their group.
    private static func sorted(_ submissions: [ReviewSubmissionModel]) -> [ReviewSubmissionModel] {
        submissions.sorted { lhs, rhs in
            let lhsDraft = lhs.state == "READY_FOR_REVIEW"
            let rhsDraft = rhs.state == "READY_FOR_REVIEW"
            if lhsDraft != rhsDraft {
                return lhsDraft
            }
            return (lhs.submittedDate ?? .distantPast) > (rhs.submittedDate ?? .distantPast)
        }
    }
}
