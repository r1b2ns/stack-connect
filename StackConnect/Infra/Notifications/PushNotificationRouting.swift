import Foundation
import UserNotifications

// MARK: - Categories

/// The notification categories of the relay's alert pushes (plan
/// `push-subscription.md`, "Phase 3 contract": `aps.category`).
enum PushNotificationCategory {
    /// Every code host alert but the deploy approval: no actions.
    static let codeHostAlert = "CODE_HOST_ALERT"
    /// "Deploy waiting for approval": Approve / Reject.
    static let deployApproval = "DEPLOY_APPROVAL"

    static let approveAction = "DEPLOY_APPROVE"
    static let rejectAction = "DEPLOY_REJECT"

    /// Registered at launch (`AppDelegate`). The review actions need the
    /// device unlocked; Reject is destructive. Neither opens the app: the
    /// review runs in the background with the user's token.
    static var all: Set<UNNotificationCategory> {
        let approve = UNNotificationAction(
            identifier: approveAction,
            title: String(localized: "Approve", comment: "Action of a 'Deploy waiting for approval' notification: approves the deployment on GitHub."),
            options: [.authenticationRequired]
        )
        let reject = UNNotificationAction(
            identifier: rejectAction,
            title: String(localized: "Reject", comment: "Action of a 'Deploy waiting for approval' notification: rejects the deployment on GitHub."),
            options: [.authenticationRequired, .destructive]
        )
        return [
            UNNotificationCategory(identifier: codeHostAlert, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: deployApproval, actions: [approve, reject], intentIdentifiers: [])
        ]
    }
}

// MARK: - Payload

/// The `sc` part of a relay alert push (`"sc": { "v": 1, "kind", "host",
/// "accountId", "repositoryId", "deepLink", "approval"? }`).
struct CodeHostAlertPayload: Equatable, Sendable {

    struct Approval: Equatable, Sendable {
        let runId: String
        /// The environment's name; absent when the relay doesn't know it
        /// (`workflow_job` carries none): every pending deployment of the
        /// run the user can approve is reviewed then.
        let environment: String?
    }

    let kind: String?
    let host: String?
    let accountId: String?
    let repositoryId: String?
    let deepLink: URL?
    let approval: Approval?

    init(kind: String? = nil, host: String? = nil, accountId: String? = nil, repositoryId: String? = nil,
         deepLink: URL? = nil, approval: Approval? = nil) {
        self.kind = kind
        self.host = host
        self.accountId = accountId
        self.repositoryId = repositoryId
        self.deepLink = deepLink
        self.approval = approval
    }

    /// `nil` when `userInfo` has no `sc` dictionary (a local notification).
    init?(userInfo: [AnyHashable: Any]) {
        guard let sc = userInfo["sc"] as? [String: Any] else { return nil }
        kind = sc["kind"] as? String
        host = sc["host"] as? String
        accountId = sc["accountId"] as? String
        repositoryId = sc["repositoryId"] as? String
        deepLink = (sc["deepLink"] as? String).flatMap(URL.init(string:))
        if let approval = sc["approval"] as? [String: Any], let runId = Self.string(approval["runId"]), !runId.isEmpty {
            let environment = (approval["environment"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            self.approval = Approval(runId: runId, environment: environment)
        } else {
            approval = nil
        }
    }

    /// A string, or a number sent as one.
    private static func string(_ value: Any?) -> String? {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }
}

// MARK: - Response routing

/// A deployment review asked from a push action.
struct DeploymentReviewRequest: Equatable, Sendable {
    let accountId: String
    let repositoryId: String
    let runId: String
    let environment: String?
    let state: CodeDeploymentReviewState
}

/// What a notification response does.
enum NotificationResponseOutcome: Equatable {
    /// The notification was tapped: open its deep link.
    case open(URL)
    /// Approve / Reject of a deploy approval push.
    case reviewDeployment(DeploymentReviewRequest)
    case none
}

/// Decides what a notification response does from its payload and action:
/// the relay's pushes carry `sc.deepLink`, the app's local notifications
/// `deeplink`.
enum NotificationResponseRouter {

    static func outcome(userInfo: [AnyHashable: Any], actionIdentifier: String) -> NotificationResponseOutcome {
        let payload = CodeHostAlertPayload(userInfo: userInfo)
        switch actionIdentifier {
        case PushNotificationCategory.approveAction, PushNotificationCategory.rejectAction:
            guard let payload, let approval = payload.approval, let accountId = payload.accountId,
                  let repositoryId = payload.repositoryId else { return .none }
            let state: CodeDeploymentReviewState = actionIdentifier == PushNotificationCategory.approveAction ? .approved : .rejected
            return .reviewDeployment(DeploymentReviewRequest(accountId: accountId, repositoryId: repositoryId,
                                                             runId: approval.runId, environment: approval.environment, state: state))
        case UNNotificationDefaultActionIdentifier:
            if let url = payload?.deepLink, url.scheme == DeepLink.scheme {
                return .open(url)
            }
            if let raw = userInfo["deeplink"] as? String, let url = URL(string: raw) {
                return .open(url)
            }
            return .none
        default:
            // Dismissed, or an action the app doesn't know.
            return .none
        }
    }
}
