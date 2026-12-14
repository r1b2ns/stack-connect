import Foundation
import StackProtocols
import UserNotifications

// MARK: - Result

/// How a deployment review from a push action ended.
enum DeploymentReviewOutcome: Equatable, Sendable {
    /// Sent for `count` environments.
    case reviewed(count: Int)
    /// The user isn't a reviewer of any waiting deployment, or the token
    /// may not review (403 / 404).
    case notAllowed
    /// Nothing waits anymore, or GitHub refused it as already reviewed (422 / 409).
    case alreadyDecided
    /// GitHub didn't answer (offline, network, 5xx, rate limit).
    case unreachable
    /// The account, its token or the repository is gone from the app, or
    /// the flag is OFF.
    case unavailable
    /// GitLab: the deployment is blocked by a manual job only, not by an
    /// approval: nothing is approved (the job is the user's to run).
    case manualActionOnly
    /// GitLab: the user started the deployment and the protected
    /// environment doesn't allow self-approval.
    case selfApprovalNotAllowed
    /// GitLab: approved, but its job couldn't be started.
    case approvedJobNotStarted

    var analyticsCategory: AnalyticsErrorCategory? {
        switch self {
        case .reviewed:               return nil
        case .notAllowed:             return .forbidden
        case .alreadyDecided:         return .duplicate
        case .unreachable:            return .network
        case .unavailable:            return .invalidCredentials
        case .manualActionOnly:       return .validation
        case .selfApprovalNotAllowed: return .forbidden
        case .approvedJobNotStarted:  return .server
        }
    }

    /// The permission to ask a manager or admin for: being an approver of
    /// the environment, when the host said the user may not review it;
    /// `nil` for every other outcome (GitLab's self-approval included: no
    /// role fixes it for the deployment's own author).
    var permissionKind: CodeHostPermissionKind? {
        switch self {
        case .notAllowed:
            return .approveDeployments
        case .reviewed, .alreadyDecided, .unreachable, .unavailable, .manualActionOnly, .selfApprovalNotAllowed, .approvedJobNotStarted:
            return nil
        }
    }

    static func from(_ error: Error) -> DeploymentReviewOutcome {
        switch error as? CodeDeploymentApprovalError {
        case .selfApprovalNotAllowed?: return .selfApprovalNotAllowed
        case .notAllowed?:             return .notAllowed
        case nil:                      break
        }
        switch CodeHostError.from(error) {
        case .missingScope, .notFound, .invalidToken, .organizationNotFound, .instanceNotFound:
            return .notAllowed
        case .actionRejected:
            return .alreadyDecided
        case .rateLimited, .offline, .server, .network, .invalidResponse:
            return .unreachable
        }
    }
}

// MARK: - Failure notice

/// Tells the person a review from a push action didn't go through (the
/// action runs in the background: nothing else would show).
@MainActor
protocol DeploymentReviewNotifying: AnyObject {
    func notifyFailure(_ outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) async
}

/// A local notification that opens the run.
@MainActor
final class LocalDeploymentReviewNotifier: DeploymentReviewNotifying {

    func notifyFailure(_ outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) async {
        let host = request.host ?? .github
        guard let text = Self.text(for: outcome, state: request.state, host: host) else { return }
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        // A GitLab deployment names no pipeline, an Azure DevOps approval
        // not always: their repository opens.
        let link: DeepLink = request.gitLab == nil && !request.runId.isEmpty
            ? .pipelineRun(accountId: request.accountId, repositoryId: request.repositoryId, runId: request.runId)
            : .repository(accountId: request.accountId, repositoryId: request.repositoryId)
        content.userInfo = Self.userInfo(link: link, permissionRequest: Self.permissionRequest(for: outcome, request: request))
        if content.userInfo[Self.permissionRequestKey] != nil {
            // "Ask an Admin" among the notice's actions.
            content.categoryIdentifier = PushNotificationCategory.deployReviewDenied
        }
        let notification = UNNotificationRequest(identifier: "deploymentReview.\(UUID().uuidString)", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(notification)
        } catch {
            Log.print.error("[PushAlerts] Review failure notice not posted: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The `userInfo` key of the "Ask an Admin" request
    /// (`CodeHostPermissionRequest.userInfo`).
    static let permissionRequestKey = "permissionRequest"

    /// The request "Ask an Admin" shares from the failure notice: the
    /// repository and environment the review was for; `nil` when the
    /// outcome isn't about a permission.
    static func permissionRequest(for outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) -> CodeHostPermissionRequest? {
        guard let kind = outcome.permissionKind else { return nil }
        return CodeHostPermissionRequest(kind: kind, repositoryId: request.repositoryId, environment: request.environment)
    }

    /// The notice's `userInfo`: its deep link and, for a permission
    /// failure, the request (display values only, never a token).
    static func userInfo(link: DeepLink, permissionRequest: CodeHostPermissionRequest?) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = ["deeplink": link.url.absoluteString]
        if let permissionRequest {
            info[permissionRequestKey] = permissionRequest.userInfo
        }
        return info
    }

    static func text(for outcome: DeploymentReviewOutcome, state: CodeDeploymentReviewState,
                     host: CodeHostKind = .github) -> (title: String, body: String)? {
        if host == .gitlab {
            return gitLabText(for: outcome, state: state)
        }
        if host == .azureDevOps {
            return azureText(for: outcome, state: state)
        }
        let title = state == .approved
            ? String(localized: "Deployment not approved", comment: "Local notification title: the Approve action of a deploy approval push failed.")
            : String(localized: "Deployment not rejected", comment: "Local notification title: the Reject action of a deploy approval push failed.")
        switch outcome {
        case .reviewed:
            return nil
        case .notAllowed:
            return (title, String(localized: "Your GitHub account can't review this deployment. You need to be one of the environment's required reviewers, and your token needs the Deployments permission.",
                                  comment: "Local notification body: the user may not review the deployment. 'Deployments' is a GitHub permission name: keep it as is."))
        case .alreadyDecided:
            return (title, String(localized: "This deployment was already reviewed, or isn't waiting anymore.",
                                  comment: "Local notification body: the deployment no longer waits for a review."))
        case .unreachable:
            return (title, String(localized: "GitHub couldn't be reached. Open the run to try again.",
                                  comment: "Local notification body: network or server failure while reviewing a deployment."))
        case .unavailable:
            return (title, String(localized: "The GitHub account of this repository isn't connected in StackConnect anymore.",
                                  comment: "Local notification body: the account or its token is gone from the app."))
        case .manualActionOnly, .selfApprovalNotAllowed, .approvedJobNotStarted:
            // GitLab only.
            return gitLabText(for: outcome, state: state)
        }
    }

    private static func azureText(for outcome: DeploymentReviewOutcome, state: CodeDeploymentReviewState) -> (title: String, body: String)? {
        let title = state == .approved
            ? String(localized: "Deployment not approved", comment: "Local notification title: the Approve action of a deploy approval push failed.")
            : String(localized: "Deployment not rejected", comment: "Local notification title: the Reject action of a deploy approval push failed.")
        switch outcome {
        case .reviewed:
            return nil
        case .notAllowed:
            return (title, String(localized: "Your Azure DevOps account can't approve this run. You need to be one of the approvers of this stage, and your token needs the Build (Read & execute) scope.",
                                  comment: "Local notification body: the user may not approve the Azure DevOps run. 'Build (Read & execute)' is an Azure DevOps scope name: keep it as is."))
        case .alreadyDecided, .manualActionOnly, .approvedJobNotStarted:
            // The last two are GitLab's: never for Azure DevOps.
            return (title, String(localized: "This deployment was already reviewed, or isn't waiting anymore.",
                                  comment: "Local notification body: the deployment no longer waits for a review."))
        case .unreachable:
            return (title, String(localized: "Azure DevOps couldn't be reached. Open the run to try again.",
                                  comment: "Local notification body: network or server failure while approving an Azure DevOps run."))
        case .unavailable:
            return (title, String(localized: "The Azure DevOps account of this repository isn't connected in StackConnect anymore.",
                                  comment: "Local notification body: the Azure DevOps account or its token is gone from the app."))
        case .selfApprovalNotAllowed:
            return (title, String(localized: "Azure DevOps doesn't let you approve a run you started. Ask another approver.",
                                  comment: "Local notification body: Azure DevOps refused the approval because the user started the run."))
        }
    }

    private static func gitLabText(for outcome: DeploymentReviewOutcome, state: CodeDeploymentReviewState) -> (title: String, body: String)? {
        let title = state == .approved
            ? String(localized: "Deployment not approved", comment: "Local notification title: the Approve action of a deploy approval push failed.")
            : String(localized: "Deployment not rejected", comment: "Local notification title: the Reject action of a deploy approval push failed.")
        switch outcome {
        case .reviewed:
            return nil
        case .notAllowed:
            return (title, String(localized: "Your GitLab account can't approve this deployment. You need to be an approver of the protected environment, and your token needs the api scope.",
                                  comment: "Local notification body: the user may not approve the GitLab deployment. 'api' is a GitLab token scope: keep it as is."))
        case .alreadyDecided:
            return (title, String(localized: "This deployment was already reviewed, or isn't waiting anymore.",
                                  comment: "Local notification body: the deployment no longer waits for a review."))
        case .unreachable:
            return (title, String(localized: "GitLab couldn't be reached. Open the repository to try again.",
                                  comment: "Local notification body: network or server failure while reviewing a GitLab deployment."))
        case .unavailable:
            return (title, String(localized: "The GitLab account of this repository isn't connected in StackConnect anymore.",
                                  comment: "Local notification body: the GitLab account or its token is gone from the app."))
        case .manualActionOnly:
            return (title, String(localized: "This deployment is waiting for someone to run its manual job, not for an approval. Run the job in GitLab.",
                                  comment: "Local notification body: Approve was tapped on a GitLab deployment that only waits for a manual job."))
        case .selfApprovalNotAllowed:
            return (title, String(localized: "GitLab doesn't let you approve your own deployment. Ask another approver, or allow self-approval in the protected environment's settings.",
                                  comment: "Local notification body: GitLab refused the approval because the user started the deployment."))
        case .approvedJobNotStarted:
            return (String(localized: "Deployment approved", comment: "Local notification title: a GitLab deployment was approved, but its job didn't start."),
                    String(localized: "The deployment was approved, but its job didn't start. Run it in GitLab.",
                           comment: "Local notification body: a GitLab deployment was approved, but starting its manual job failed."))
        }
    }
}

// MARK: - Handler

@MainActor
protocol DeploymentApprovalHandling: AnyObject {
    @discardableResult
    func handle(_ request: DeploymentReviewRequest) async -> DeploymentReviewOutcome
}

/// Runs the Approve / Reject action of a "Deploy waiting for approval" push
/// (plan `push-subscription.md`, "Phase 3 contract"), with the token of the
/// account named by `sc.accountId`. GitHub: reads the run's pending
/// deployments, keeps those the user can approve (by environment name when
/// the push names one, all of them otherwise), and sends the review.
/// GitLab ("Phase 3 contract: GitLab"): Approve checks the deployment still
/// waits for an approval (not only for a manual job), approves it, then,
/// once no approval is missing, plays its job; Reject only rejects. Azure
/// DevOps ("Phase 3 contract: Azure DevOps"): approves or rejects the
/// pending approval through the Approvals API. A failure posts a local
/// notification saying why. Flag `ciLiveActivity`.
@MainActor
final class DeploymentApprovalHandler: DeploymentApprovalHandling {

    static let shared = DeploymentApprovalHandler()

    private let injectedStorage: PersistentStorable?
    private let keychain: KeyStorable
    private let injectedProviders: (any CodeHostProviderMaking)?
    private let injectedNotifier: DeploymentReviewNotifying?
    private let analytics: AnalyticsTracking
    private let featureFlags: FeatureFlags

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        notifier: DeploymentReviewNotifying? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared
    ) {
        self.injectedStorage = storage
        self.keychain = keychain
        self.injectedProviders = providers
        self.injectedNotifier = notifier
        self.analytics = analytics
        self.featureFlags = featureFlags
    }

    /// Read late: the DEBUG fake data mode swaps them at launch.
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }
    private var providers: any CodeHostProviderMaking { injectedProviders ?? BackendEnvironment.codeHostProviders }
    private lazy var notifier: DeploymentReviewNotifying = injectedNotifier ?? LocalDeploymentReviewNotifier()

    @discardableResult
    func handle(_ request: DeploymentReviewRequest) async -> DeploymentReviewOutcome {
        let outcome = await review(request)
        track(outcome, state: request.state, source: request.source)
        switch outcome {
        case .reviewed(let count):
            Log.print.info("[PushAlerts] Deployment \(request.state.rawValue, privacy: .public) (\(count) environments)")
        default:
            Log.print.notice("[PushAlerts] Deployment review failed: \(outcome.analyticsCategory?.rawValue ?? "unknown", privacy: .public)")
            await notifier.notifyFailure(outcome, request: request)
        }
        return outcome
    }

    // MARK: - Private

    private func review(_ request: DeploymentReviewRequest) async -> DeploymentReviewOutcome {
        guard featureFlags.isEnabled(.ciLiveActivity),
              let account = (try? await storage.fetch(AccountModel.self, id: request.accountId)) ?? nil
        else { return .unavailable }
        if let target = request.gitLab {
            guard account.providerType.codeHost == .gitlab, request.host == .gitlab,
                  let approver = providers.makeDeploymentApprover(for: account, keychain: keychain)
            else { return .unavailable }
            return await reviewGitLab(target, state: request.state, approver: approver)
        }
        if request.host == .azureDevOps {
            guard account.providerType.codeHost == .azureDevOps,
                  let approver = providers.makePipelineApprover(for: account, keychain: keychain),
                  let target = await azureTarget(for: request)
            else { return .unavailable }
            do {
                try await approver.submitPipelineApproval(approvalId: target.approvalId, projectId: target.projectId,
                                                          state: request.state, comment: "")
                return .reviewed(count: 1)
            } catch {
                return DeploymentReviewOutcome.from(error)
            }
        }
        if request.host == .gitlab {
            // The Live Activity: the pipeline and its waiting job are known,
            // the deployment is looked up.
            guard account.providerType.codeHost == .gitlab,
                  let approver = providers.makeDeploymentApprover(for: account, keychain: keychain),
                  let finder = providers.makeBlockedDeploymentFinder(for: account, keychain: keychain)
            else { return .unavailable }
            let target: GitLabDeploymentTarget
            switch await gitLabTarget(for: request, finder: finder) {
            case .found(let found): target = found
            case .ended(let outcome): return outcome
            }
            return await reviewGitLab(target, state: request.state, approver: approver)
        }
        guard account.providerType.codeHost == .github,
              let repository = await repository(id: request.repositoryId, accountId: request.accountId),
              let reviewer = providers.makeDeploymentReviewer(for: account, keychain: keychain)
        else { return .unavailable }
        do {
            let pending = try await reviewer.pendingDeployments(runId: request.runId, in: repository)
            let candidates = pending.filter { deployment in
                guard let name = request.environment else { return true }
                return deployment.environmentName.caseInsensitiveCompare(name) == .orderedSame
            }
            guard !candidates.isEmpty else { return .alreadyDecided }
            let allowed = candidates.filter(\.currentUserCanApprove)
            guard !allowed.isEmpty else { return .notAllowed }
            try await reviewer.reviewDeployments(runId: request.runId, environmentIds: allowed.map(\.environmentId),
                                                 state: request.state, comment: "", in: repository)
            return .reviewed(count: allowed.count)
        } catch {
            return DeploymentReviewOutcome.from(error)
        }
    }

    /// GitLab. Approve: the deployment must still be blocked by a missing
    /// approval (blocked by a manual job only: nothing is approved); then
    /// the approval; then, read again, when it is still blocked with no
    /// approval missing, its manual job is played (a job GitLab refuses to
    /// play, 400, isn't manual: it starts on its own). Reject: the
    /// rejection only.
    private func reviewGitLab(_ target: GitLabDeploymentTarget, state: CodeDeploymentReviewState,
                              approver: any CodeHostDeploymentApproving) async -> DeploymentReviewOutcome {
        do {
            if state == .approved {
                let before = try await approver.deploymentApprovalStatus(deploymentId: target.deploymentId, projectId: target.projectId)
                guard before.isBlocked else { return .alreadyDecided }
                guard before.awaitsApproval else {
                    Log.print.notice("[PushAlerts] GitLab deployment waits for a manual job only: not approved")
                    return .manualActionOnly
                }
            }
            try await approver.submitDeploymentApproval(deploymentId: target.deploymentId, projectId: target.projectId,
                                                        state: state, comment: "")
        } catch {
            return DeploymentReviewOutcome.from(error)
        }
        guard state == .approved else { return .reviewed(count: 1) }
        guard let jobId = target.jobId else {
            Log.print.notice("[PushAlerts] GitLab deployment approved: no job to start")
            return .reviewed(count: 1)
        }
        let after: CodeDeploymentApprovalStatus
        do {
            after = try await approver.deploymentApprovalStatus(deploymentId: target.deploymentId, projectId: target.projectId)
        } catch {
            Log.print.notice("[PushAlerts] GitLab deployment approved, not read again: \(CodeHostError.from(error).category, privacy: .public)")
            return .approvedJobNotStarted
        }
        guard after.isBlocked, after.pendingApprovalCount == 0 else {
            // More approvals to come, or it went on by itself.
            Log.print.info("[PushAlerts] GitLab deployment approved; job not played (\(after.pendingApprovalCount) approvals missing)")
            return .reviewed(count: 1)
        }
        do {
            try await approver.playJob(id: jobId, projectId: target.projectId)
            Log.print.info("[PushAlerts] GitLab deployment approved and its job started")
        } catch CodeHostError.actionRejected {
            Log.print.info("[PushAlerts] GitLab job not playable: it starts on its own")
        } catch {
            Log.print.notice("[PushAlerts] GitLab job not started: \(CodeHostError.from(error).category, privacy: .public)")
            return .approvedJobNotStarted
        }
        return .reviewed(count: 1)
    }

    private enum GitLabTargetLookup {
        case found(GitLabDeploymentTarget)
        /// The review ends here, with this outcome.
        case ended(DeploymentReviewOutcome)
    }

    /// GitLab, Live Activity: the blocked deployment of the waiting job
    /// (`approvalJobId`; else the newest of pipeline `runId`) in the
    /// repository's project. None blocked: the job only waits to be run by
    /// hand (`manualActionOnly`), nothing is approved.
    private func gitLabTarget(for request: DeploymentReviewRequest,
                              finder: any CodeHostBlockedDeploymentFinding) async -> GitLabTargetLookup {
        guard let repository = await repository(id: request.repositoryId, accountId: request.accountId) else {
            return .ended(.unavailable)
        }
        // A stored repository holds GitLab's numeric project id; one built
        // from its id alone, the percent-encoded path. The provider encodes
        // it once: pass it raw.
        let projectId = repository.externalId.removingPercentEncoding ?? repository.externalId
        do {
            guard let deploymentId = try await finder.blockedDeploymentId(jobId: request.approvalJobId, pipelineId: request.runId,
                                                                          projectId: projectId) else {
                Log.print.notice("[PushAlerts] GitLab job has no blocked deployment: it waits for a manual run only")
                return .ended(.manualActionOnly)
            }
            return .found(GitLabDeploymentTarget(projectId: projectId, deploymentId: deploymentId, jobId: request.approvalJobId))
        } catch {
            return .ended(DeploymentReviewOutcome.from(error))
        }
    }

    /// Azure DevOps: the push's approval; from the Live Activity, its
    /// approval id (`approvalJobId`) in the repository's project: the GUID
    /// stored when the repository was turned on, else the project's name
    /// (the Approvals API takes either). `nil` without an approval id.
    private func azureTarget(for request: DeploymentReviewRequest) async -> AzureApprovalTarget? {
        if let target = request.azure { return target }
        guard let approvalId = request.approvalJobId, !approvalId.isEmpty else { return nil }
        let stored = await CIPushSubscriptionStore(storage: storage).subscriptions()
            .first { $0.accountId == request.accountId && CodeRepository.isSameId($0.repositoryId, request.repositoryId) }
        if let projectId = stored?.externalProjectId, !projectId.isEmpty {
            return AzureApprovalTarget(projectId: projectId, approvalId: approvalId)
        }
        guard let project = Self.azureProjectName(repositoryId: request.repositoryId) else { return nil }
        return AzureApprovalTarget(projectId: project, approvalId: approvalId)
    }

    /// "azureDevOps:org/project/repo" → "project".
    static func azureProjectName(repositoryId: String) -> String? {
        guard let separator = repositoryId.firstIndex(of: ":") else { return nil }
        let parts = repositoryId[repositoryId.index(after: separator)...].split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }

    /// From Today's snapshot, else the stored list, else the id itself.
    private func repository(id repositoryId: String, accountId: String) async -> CodeRepository? {
        let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repositoryId)
        if let snapshot = (try? await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)) ?? nil {
            return snapshot.repository
        }
        let cache = (try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))) ?? nil
        if let repository = cache?.repositories.first(where: { CodeRepository.isSameId($0.id, repositoryId) }) {
            return repository
        }
        return CodeHostDeepLinkResolver.repository(fromId: repositoryId)
    }

    private func track(_ outcome: DeploymentReviewOutcome, state: CodeDeploymentReviewState,
                       source: AnalyticsDeploymentReviewSource) {
        var parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.verdict: .string(state.rawValue),
            AnalyticsParameterKey.source: .string(source.rawValue)
        ]
        if let category = outcome.analyticsCategory {
            parameters[AnalyticsParameterKey.errorCategory] = .string(category.rawValue)
            analytics.track(.action(.reviewDeployment, on: nil, result: .failure, parameters: parameters))
        } else {
            analytics.track(.action(.reviewDeployment, on: nil, result: .success, parameters: parameters))
        }
    }
}
