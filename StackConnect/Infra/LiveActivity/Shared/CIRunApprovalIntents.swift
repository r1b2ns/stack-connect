import AppIntents
import Foundation

// Compiled into BOTH the app and the widget extension (project.yml lists this
// file in the extension's sources): the extension draws the CI run Live
// Activity's Approve / Reject buttons with `Button(intent:)`, and the system
// runs a `LiveActivityIntent`'s `perform()` in the APP's process, where the
// account tokens (Keychain) and the approval logic live. The extension builds
// with `WIDGET_EXTENSION` set, so its copy of `perform()` does nothing (it is
// never called there: the app's copy runs). Keep the rest free of app types.

/// What a Live Activity review decides. Codable: the app writes it into the
/// activity's local "submitting" state (`ContentState.submittingVerdict`).
enum CIRunApprovalVerdict: String, Codable, Hashable, Sendable {
    case approve
    case reject
}

/// One tap on the CI run Live Activity's Approve / Reject: the run (its
/// `runKey`, "<accountId>|<repositoryId>|<runId>") and the job waiting
/// (`ContentState.approvalJobId`).
struct CIRunApprovalAction: Equatable, Sendable {
    let runKey: String
    let approvalJobId: String?
    let verdict: CIRunApprovalVerdict

    /// The parts of `runKey`; `nil` when it isn't "<account>|<repository>|<run>".
    /// The account id and the run id never hold a "|": the repository id is
    /// what lies between the first and the last one.
    var run: (accountId: String, repositoryId: String, runId: String)? {
        guard let first = runKey.firstIndex(of: "|"), let last = runKey.lastIndex(of: "|"), first < last else { return nil }
        let accountId = String(runKey[..<first])
        let repositoryId = String(runKey[runKey.index(after: first)..<last])
        let runId = String(runKey[runKey.index(after: last)...])
        guard !accountId.isEmpty, !repositoryId.isEmpty, !runId.isEmpty else { return nil }
        return (accountId, repositoryId, runId)
    }
}

// The titles are App Intents metadata (static literals); their translator
// comments live in both catalogs (the app's and the extension's).

/// The Live Activity's Approve button. Needs the iPhone unlocked
/// (`requiresAuthentication`): approving a deployment from a locked screen
/// would let anyone holding the phone ship to production.
struct ApproveCIRunDeploymentIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Approve deployment"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "CI run")
    var runKey: String

    @Parameter(title: "Waiting job")
    var approvalJobId: String?

    init() {}

    init(runKey: String, approvalJobId: String?) {
        self.runKey = runKey
        self.approvalJobId = approvalJobId
    }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await CIRunApprovalPerformer.shared.perform(
            CIRunApprovalAction(runKey: runKey, approvalJobId: approvalJobId, verdict: .approve)
        )
        #endif
        return .result()
    }
}

/// The Live Activity's Reject button. Needs the iPhone unlocked, like Approve.
struct RejectCIRunDeploymentIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Reject deployment"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "CI run")
    var runKey: String

    @Parameter(title: "Waiting job")
    var approvalJobId: String?

    init() {}

    init(runKey: String, approvalJobId: String?) {
        self.runKey = runKey
        self.approvalJobId = approvalJobId
    }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await CIRunApprovalPerformer.shared.perform(
            CIRunApprovalAction(runKey: runKey, approvalJobId: approvalJobId, verdict: .reject)
        )
        #endif
        return .result()
    }
}
