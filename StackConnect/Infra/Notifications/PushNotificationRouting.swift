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
    /// App Store Connect alerts (Phase 4): no actions; the Notification
    /// Service Extension writes their text and deep link.
    static let appStoreConnectAlert = "ASC_ALERT"
    /// Revenue alerts (App Store Server Notifications): no actions; the
    /// Notification Service Extension writes their text and deep link.
    static let revenue = "ASC_REVENUE"

    /// The app's own notice that a review from a push action or the Live
    /// Activity was refused for a missing permission: "Ask an Admin".
    static let deployReviewDenied = "DEPLOY_REVIEW_DENIED"

    static let approveAction = "DEPLOY_APPROVE"
    static let rejectAction = "DEPLOY_REJECT"
    /// Opens the app on the share sheet with the permission request.
    static let askAdminAction = "ASK_ADMIN"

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
        let askAdmin = UNNotificationAction(
            identifier: askAdminAction,
            title: StackPermissionRequestShareLink.title,
            options: [.foreground]
        )
        return [
            UNNotificationCategory(identifier: codeHostAlert, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: deployReviewDenied, actions: [askAdmin], intentIdentifiers: []),
            UNNotificationCategory(identifier: appStoreConnectAlert, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: revenue, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: deployApproval, actions: [approve, reject], intentIdentifiers: [])
        ]
    }
}

// MARK: - Payload

/// The `sc` part of a relay alert push (`"sc": { "v": 1, "kind", "host",
/// "accountId", "repositoryId", "deepLink", "approval"? }`).
struct CodeHostAlertPayload: Equatable, Sendable {

    struct Approval: Equatable, Sendable {
        /// GitHub: the run whose deployments wait. GitLab: the deployment's
        /// job (the deployment carries no pipeline id). Azure DevOps: the
        /// run (build) id when the relay knows it, else empty.
        let runId: String
        /// The environment's name; absent when the relay doesn't know it
        /// (`workflow_job` carries none): every pending deployment of the
        /// run the user can approve is reviewed then.
        let environment: String?
        /// GitLab's deployment (`sc.approval = {deploymentId, jobId,
        /// environment, projectId}`); `nil` on GitHub (`{runId,
        /// environment}`).
        var gitLab: GitLabDeploymentTarget? = nil
        /// Azure DevOps' approval (`sc.approval = {approvalId, projectId,
        /// runId?, stageName?, environment?}`); `nil` on the other hosts.
        var azure: AzureApprovalTarget? = nil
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
        approval = (sc["approval"] as? [String: Any]).flatMap { Self.approval(from: $0, host: sc["host"] as? String) }
    }

    /// GitHub's `{runId, environment?}`, GitLab's `{deploymentId, jobId,
    /// environment, projectId}`, or Azure DevOps' `{approvalId, projectId,
    /// runId?, stageName?, environment?}` (told apart by `sc.host`, else by
    /// `deploymentId` / `approvalId`). `nil` when what the review needs is
    /// missing.
    private static func approval(from approval: [String: Any], host: String?) -> Approval? {
        let environment = (approval["environment"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let isAzure = host.map { $0 == CodeHostKind.azureDevOps.rawValue } ?? (approval["approvalId"] != nil)
        if isAzure {
            guard let approvalId = nonEmpty(approval["approvalId"]), let projectId = nonEmpty(approval["projectId"]) else { return nil }
            // Azure names an environment only for an environment check:
            // the stage stands for it otherwise.
            return Approval(runId: nonEmpty(approval["runId"]) ?? "", environment: environment ?? nonEmpty(approval["stageName"]),
                            azure: AzureApprovalTarget(projectId: projectId, approvalId: approvalId))
        }
        let isGitLab = host.map { $0 == CodeHostKind.gitlab.rawValue } ?? (approval["deploymentId"] != nil)
        if isGitLab {
            guard let deploymentId = nonEmpty(approval["deploymentId"]), let projectId = nonEmpty(approval["projectId"]) else { return nil }
            let jobId = nonEmpty(approval["jobId"])
            return Approval(runId: jobId ?? "", environment: environment,
                            gitLab: GitLabDeploymentTarget(projectId: projectId, deploymentId: deploymentId, jobId: jobId))
        }
        guard let runId = nonEmpty(approval["runId"]) else { return nil }
        return Approval(runId: runId, environment: environment)
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        string(value).flatMap { $0.isEmpty ? nil : $0 }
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

/// A GitLab deployment waiting for approval, as the relay names it.
struct GitLabDeploymentTarget: Equatable, Sendable {
    /// GitLab's numeric project id.
    let projectId: String
    let deploymentId: String
    /// The deployment's job, played once no approval is missing; `nil`
    /// when the relay didn't send it (the job is then left to the user).
    let jobId: String?
}

/// An Azure DevOps pipeline approval waiting, as the relay names it.
struct AzureApprovalTarget: Equatable, Sendable {
    /// The project's GUID (the Approvals API is per project).
    let projectId: String
    let approvalId: String
}

/// A deployment review asked from a push action.
struct DeploymentReviewRequest: Equatable, Sendable {
    let accountId: String
    let repositoryId: String
    /// GitHub: the run. GitLab: the job (`gitLab` says what to review).
    /// Azure DevOps: the run when known (`azure` says what to review),
    /// else empty.
    let runId: String
    let environment: String?
    let state: CodeDeploymentReviewState
    /// GitLab's deployment; `nil` for a GitHub run, and for a GitLab review
    /// from the Live Activity (which knows the pipeline and its waiting job,
    /// not the deployment: the handler looks it up, `approvalJobId`).
    var gitLab: GitLabDeploymentTarget? = nil
    /// Azure DevOps' approval, from the push; `nil` on the other hosts, and
    /// for a review from the Live Activity (`approvalJobId` then carries
    /// the approval id, the project comes from the repository).
    var azure: AzureApprovalTarget? = nil
    /// GitLab, Live Activity: the job waiting (manual / blocked deploy job)
    /// whose blocked deployment is reviewed; `runId` is then the pipeline.
    /// `nil`: the newest blocked deployment of the pipeline. Azure DevOps,
    /// Live Activity: the pending approval's id.
    var approvalJobId: String? = nil
    /// Where the review was asked from (analytics `source`).
    var source: AnalyticsDeploymentReviewSource = .notification

    /// The host, from the repository id ("gitlab:group/app").
    var host: CodeHostKind? {
        repositoryId.split(separator: ":", maxSplits: 1).first.flatMap { CodeHostKind(rawValue: String($0)) }
    }
}

/// What a notification response does.
enum NotificationResponseOutcome: Equatable {
    /// The notification was tapped: open its deep link.
    case open(URL)
    /// Approve / Reject of a deploy approval push.
    case reviewDeployment(DeploymentReviewRequest)
    /// "Ask an Admin" of a review refused for a missing permission: the
    /// share sheet with the request.
    case sharePermissionRequest(CodeHostPermissionRequest)
    case none
}

/// Decides what a notification response does from its payload and action:
/// the relay's pushes carry `sc.deepLink`, the app's local notifications
/// `deeplink`. An App Store Connect push gets its link from the
/// Notification Service Extension; when the extension couldn't run, the
/// hook id is resolved here (`appStoreHookLink`).
enum NotificationResponseRouter {

    /// The app of an App Store Connect hook, from the App Group directory.
    static func appStoreHookLink(hookId: String) -> URL? {
        AppStoreHookDirectory.shared.entry(hookId: hookId).map { DeepLink.app(accountId: $0.accountId, appId: $0.appId).url }
    }

    /// The Revenue screen of a revenue hook's app, from the App Group
    /// directory.
    static func revenueHookLink(hookId: String) -> URL? {
        AppStoreRevenueHookDirectory.shared.entry(hookId: hookId).map { DeepLink.revenue(accountId: $0.accountId, appId: $0.appId).url }
    }

    static func outcome(userInfo: [AnyHashable: Any], actionIdentifier: String,
                        appStoreHookLink: (String) -> URL? = NotificationResponseRouter.appStoreHookLink(hookId:),
                        revenueHookLink: (String) -> URL? = NotificationResponseRouter.revenueHookLink(hookId:)) -> NotificationResponseOutcome {
        let payload = CodeHostAlertPayload(userInfo: userInfo)
        switch actionIdentifier {
        case PushNotificationCategory.approveAction, PushNotificationCategory.rejectAction:
            guard let payload, let approval = payload.approval, let accountId = payload.accountId,
                  let repositoryId = payload.repositoryId else { return .none }
            let state: CodeDeploymentReviewState = actionIdentifier == PushNotificationCategory.approveAction ? .approved : .rejected
            return .reviewDeployment(DeploymentReviewRequest(accountId: accountId, repositoryId: repositoryId,
                                                             runId: approval.runId, environment: approval.environment, state: state,
                                                             gitLab: approval.gitLab, azure: approval.azure))
        case PushNotificationCategory.askAdminAction:
            guard let info = userInfo[LocalDeploymentReviewNotifier.permissionRequestKey] as? [String: Any],
                  let request = CodeHostPermissionRequest(userInfo: info) else { return .none }
            return .sharePermissionRequest(request)
        case UNNotificationDefaultActionIdentifier:
            if let url = payload?.deepLink, url.scheme == DeepLink.scheme {
                return .open(url)
            }
            if let raw = userInfo["deeplink"] as? String, let url = URL(string: raw) {
                return .open(url)
            }
            // A revenue push the extension didn't rewrite (its hook id is a
            // revenue hook's, not a webhook's).
            if let revenue = AppStoreRevenueAlertPayload(userInfo: userInfo) {
                return revenueHookLink(revenue.hookId).map(NotificationResponseOutcome.open) ?? .none
            }
            if let appStore = AppStoreAlertPayload(userInfo: userInfo), let url = appStoreHookLink(appStore.hookId) {
                return .open(url)
            }
            return .none
        default:
            // Dismissed, or an action the app doesn't know.
            return .none
        }
    }
}
