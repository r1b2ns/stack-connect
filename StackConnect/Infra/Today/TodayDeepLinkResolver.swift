import Foundation

/// Resolves Today's deep links (`delivery`, `pipelineRun`) from stored data:
/// the screen they open, or `nil` when what they name left the stored data
/// (the delivery ended more than a day ago, the run is no longer among the
/// repository's recent runs, the account is gone). The handler then falls
/// back to Today.
@MainActor
struct TodayDeepLinkResolver {

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared
    var now: () -> Date = Date.init

    func route(for link: DeepLink) async -> HomeRoute? {
        switch link {
        case let .delivery(accountId, repositoryId, runId):
            return await deliveryRoute(accountId: accountId, repositoryId: repositoryId, runId: runId)
        case let .pipelineRun(accountId, repositoryId, runId):
            return await runRoute(accountId: accountId, repositoryId: repositoryId, runId: runId)
        case .home, .reviews, .networkAudit, .testFlight, .remoteConfig, .certificates, .app, .review, .reimport,
             .analyticsDashboard, .today, .pullRequest, .repository, .revenue,
             .pushSubscriptionManage, .pushSubscriptionSubscribe:
            return nil
        }
    }

    /// The tracker of the delivery, as `DeliveryDataLoader` builds it now.
    /// A delivery no longer built (its run left the stored runs) falls back
    /// to the run's detail when the run is still stored.
    private func deliveryRoute(accountId: String, repositoryId: String, runId: String) async -> HomeRoute? {
        guard let account = await account(accountId) else { return nil }
        let id = Delivery.id(accountId: accountId, repositoryId: repositoryId, runId: runId)
        let deliveries = await DeliveryDataLoader(storage: storage, featureFlags: featureFlags).deliveries(now: now())
        if let delivery = deliveries.first(where: { $0.id == id }) {
            return .deliveryTracker(delivery: delivery, account: account)
        }
        Log.print.info("[DeepLink] Delivery link to a delivery no longer stored: trying its run")
        return await runRoute(accountId: accountId, repositoryId: repositoryId, runId: runId)
    }

    private func runRoute(accountId: String, repositoryId: String, runId: String) async -> HomeRoute? {
        guard let account = await account(accountId) else { return nil }
        let id = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repositoryId)
        guard let snapshot = (try? await storage.fetch(CodeHostRepositorySnapshot.self, id: id)) ?? nil,
              let run = snapshot.runs.first(where: { $0.id == runId })
        else { return nil }
        return .pipelineRunDetail(run: run, repository: snapshot.repository, account: account)
    }

    private func account(_ accountId: String) async -> AccountModel? {
        guard var account = (try? await storage.fetch(AccountModel.self, id: accountId)) ?? nil else { return nil }
        account.fillMissingRules()
        return account
    }
}
