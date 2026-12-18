import Foundation
import StackProtocols

/// Removes every webhook StackConnect Push created on this device: the
/// "Remove webhooks" answer of the prompt shown once after the subscription
/// lapsed (plan `push-billing.md` A3).
@MainActor
protocol PushWebhooksRemoving: AnyObject {
    /// Best effort: the turned-on repositories' and apps' webhooks and relay
    /// hooks, account by account. What failed stays (and the relay drops its
    /// own hooks 30 days after the lapse).
    @discardableResult
    func removeEveryWebhook() async -> PushHookRemovalReport
}

/// Through the services that turn push off when an account is deleted
/// (`AccountCascadeDeleter`), for every stored account.
@MainActor
final class PushLapseWebhookRemover: PushWebhooksRemoving {

    private let storage: PersistentStorable
    private let ciPushSubscriptions: (any CIPushSubscriptionManaging)?
    private let appStorePush: (any AppStorePushManaging)?
    private let googlePlayRevenue: (any GooglePlayRevenueAlertManaging)?

    init(storage: PersistentStorable? = nil,
         ciPushSubscriptions: (any CIPushSubscriptionManaging)? = CIPushSubscriptionService.forAccountDeletion,
         appStorePush: (any AppStorePushManaging)? = AppStorePushService.forAccountDeletion,
         googlePlayRevenue: (any GooglePlayRevenueAlertManaging)? = GooglePlayRevenueAlertService.forAccountDeletion) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.ciPushSubscriptions = ciPushSubscriptions
        self.appStorePush = appStorePush
        self.googlePlayRevenue = googlePlayRevenue
    }

    @discardableResult
    func removeEveryWebhook() async -> PushHookRemovalReport {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[PushLapse] Accounts not read: \(error.localizedDescription, privacy: .public)")
            return .none
        }
        var report = PushHookRemovalReport.none
        for account in accounts {
            if account.providerType.codeHost != nil, let ciPushSubscriptions {
                let repositories = await CodeRepositoryListCache.stored(accountId: account.id, storage: storage)?.repositories ?? []
                report = report + (await ciPushSubscriptions.removeAll(of: account, repositories: repositories))
            }
            if account.providerType == .apple, let appStorePush {
                report = report + (await appStorePush.removeAll(of: account))
            }
            if account.providerType == .googlePlay, let googlePlayRevenue {
                report = report + (await googlePlayRevenue.removeAll(of: account))
            }
        }
        Log.print.info("[PushLapse] Removed webhooks: \(report.total - report.leftovers.count) of \(report.total)")
        return report
    }
}
