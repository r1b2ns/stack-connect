import Foundation
import StackProtocols

// MARK: - Progress

/// An account whose push webhooks the lapse removal goes through.
struct PushWebhookRemovalAccount: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let providerType: ProviderType
}

/// What the lapse removal reports while it runs, account by account.
enum PushWebhookRemovalEvent: Equatable, Sendable {
    /// The accounts were read: the ones it goes through, in order.
    case planned([PushWebhookRemovalAccount])
    case started(accountId: String)
    /// What the account's push services removed, and what stayed.
    case finished(accountId: String, report: PushHookRemovalReport)
}

/// Receives the lapse removal's progress, on the main actor.
typealias PushWebhookRemovalProgressHandler = @MainActor (PushWebhookRemovalEvent) -> Void

enum PushWebhookRemovalError: Error, Equatable {
    /// The stored accounts couldn't be read: nothing was removed.
    case accountsNotRead
}

// MARK: - Remover

/// Removes every webhook StackConnect Push created on this device: the
/// "Remove webhooks" answer of the prompt shown once after the subscription
/// lapsed (plan `push-billing.md` A3), behind the removal screen
/// (`PushWebhookRemovalView`).
@MainActor
protocol PushWebhooksRemoving: AnyObject {
    /// Best effort: the turned-on repositories' and apps' webhooks and relay
    /// hooks, account by account, reported to `progress`. What failed stays
    /// (and the relay drops its own hooks 30 days after the lapse). Throws
    /// only when the accounts couldn't be read (nothing removed).
    func removeEveryWebhook(progress: PushWebhookRemovalProgressHandler?) async throws -> PushHookRemovalReport
}

extension PushWebhooksRemoving {
    /// Without progress; an unreadable account list removes nothing.
    @discardableResult
    func removeEveryWebhook() async -> PushHookRemovalReport {
        (try? await removeEveryWebhook(progress: nil)) ?? .none
    }
}

/// Through the services that turn push off when an account is deleted
/// (`AccountCascadeDeleter`), for every stored account that has push.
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

    func removeEveryWebhook(progress: PushWebhookRemovalProgressHandler?) async throws -> PushHookRemovalReport {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self).filter(hasPushService)
        } catch {
            Log.print.error("[PushLapse] Accounts not read: \(error.localizedDescription, privacy: .public)")
            throw PushWebhookRemovalError.accountsNotRead
        }
        progress?(.planned(accounts.map { PushWebhookRemovalAccount(id: $0.id, name: $0.name, providerType: $0.providerType) }))
        var report = PushHookRemovalReport.none
        for account in accounts {
            progress?(.started(accountId: account.id))
            let accountReport = await removeWebhooks(of: account)
            report = report + accountReport
            progress?(.finished(accountId: account.id, report: accountReport))
        }
        Log.print.info("[PushLapse] Removed webhooks: \(report.total - report.leftovers.count) of \(report.total)")
        return report
    }

    /// The account's provider has a push service to go through.
    private func hasPushService(_ account: AccountModel) -> Bool {
        if account.providerType.codeHost != nil { return ciPushSubscriptions != nil }
        switch account.providerType {
        case .apple:      return appStorePush != nil
        case .googlePlay: return googlePlayRevenue != nil
        default:          return false
        }
    }

    private func removeWebhooks(of account: AccountModel) async -> PushHookRemovalReport {
        if account.providerType.codeHost != nil, let ciPushSubscriptions {
            let repositories = await CodeRepositoryListCache.stored(accountId: account.id, storage: storage)?.repositories ?? []
            return await ciPushSubscriptions.removeAll(of: account, repositories: repositories)
        }
        if account.providerType == .apple, let appStorePush {
            return await appStorePush.removeAll(of: account)
        }
        if account.providerType == .googlePlay, let googlePlayRevenue {
            return await googlePlayRevenue.removeAll(of: account)
        }
        return .none
    }
}
