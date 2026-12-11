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

    var analyticsCategory: AnalyticsErrorCategory? {
        switch self {
        case .reviewed:       return nil
        case .notAllowed:     return .forbidden
        case .alreadyDecided: return .duplicate
        case .unreachable:    return .network
        case .unavailable:    return .invalidCredentials
        }
    }

    static func from(_ error: Error) -> DeploymentReviewOutcome {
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
        guard let text = Self.text(for: outcome, state: request.state) else { return }
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.userInfo = ["deeplink": DeepLink.pipelineRun(accountId: request.accountId, repositoryId: request.repositoryId,
                                                            runId: request.runId).url.absoluteString]
        let notification = UNNotificationRequest(identifier: "deploymentReview.\(UUID().uuidString)", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(notification)
        } catch {
            Log.print.error("[PushAlerts] Review failure notice not posted: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func text(for outcome: DeploymentReviewOutcome, state: CodeDeploymentReviewState) -> (title: String, body: String)? {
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
/// GitHub account named by `sc.accountId`: reads the run's pending
/// deployments, keeps those the user can approve (by environment name when
/// the push names one, all of them otherwise), and sends the review. A
/// failure posts a local notification saying why. Flag `ciLiveActivity`.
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
        track(outcome, state: request.state)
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
              let account = (try? await storage.fetch(AccountModel.self, id: request.accountId)) ?? nil,
              account.providerType.codeHost == .github,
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

    /// From Today's snapshot, else the stored list, else the id itself.
    private func repository(id repositoryId: String, accountId: String) async -> CodeRepository? {
        let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repositoryId)
        if let snapshot = (try? await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)) ?? nil {
            return snapshot.repository
        }
        let cache = (try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))) ?? nil
        if let repository = cache?.repositories.first(where: { $0.id == repositoryId }) {
            return repository
        }
        return CodeHostDeepLinkResolver.repository(fromId: repositoryId)
    }

    private func track(_ outcome: DeploymentReviewOutcome, state: CodeDeploymentReviewState) {
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.verdict: .string(state.rawValue)]
        if let category = outcome.analyticsCategory {
            parameters[AnalyticsParameterKey.errorCategory] = .string(category.rawValue)
            analytics.track(.action(.reviewDeployment, on: nil, result: .failure, parameters: parameters))
        } else {
            analytics.track(.action(.reviewDeployment, on: nil, result: .success, parameters: parameters))
        }
    }
}
