import Foundation

// MARK: - Code hosts

/// What the code host sync stored for Now's Code & CI/CD widgets and Project
/// spotlight: the watched repositories' snapshots of the accounts the sync
/// covers (the same rule as `CodeHostTodayProvider`) and who each account's
/// token belongs to ("awaiting your review", "yours").
struct NowCodeHostData {
    /// By account, then repository id.
    var snapshots: [CodeHostRepositorySnapshot] = []
    /// The token owner of each account, when the sync read it.
    var users: [String: CodeHostUser] = [:]

    static let empty = NowCodeHostData()

    static func load(storage: PersistentStorable, context: TodayContext, featureFlags: FeatureFlags) async -> NowCodeHostData {
        let accountIds = Set(context.accounts.values.filter {
            $0.providerType.codeHost != nil && SyncService.isSynced($0, featureFlags: featureFlags)
        }.map(\.id))
        guard !accountIds.isEmpty else { return .empty }
        let snapshots = ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? [])
            .filter { accountIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.repository.id) < ($1.accountId, $1.repository.id) }
        var users: [String: CodeHostUser] = [:]
        for accountId in accountIds {
            if let stored = try? await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: accountId)),
               let user = stored.user {
                users[accountId] = user
            }
        }
        return NowCodeHostData(snapshots: snapshots, users: users)
    }
}

extension CodeHostRepositorySnapshot {

    /// The runs that ended in the last `window`, the latest of each workflow
    /// on each branch (a later success replaces a failure), newest first.
    func latestCompletedRuns(now: Date, window: TimeInterval = CodeHostAccountSync.runWindow) -> [CodePipelineRun] {
        let completed = runs.filter { !$0.isLive && now.timeIntervalSince($0.finishedAt ?? $0.startedAt ?? .distantPast) < window }
        let latest = Dictionary(grouping: completed, by: \.workflowBranchKey).compactMapValues { runs in
            runs.max { ($0.finishedAt ?? $0.startedAt ?? .distantPast, $0.id) < ($1.finishedAt ?? $1.startedAt ?? .distantPast, $1.id) }
        }
        return latest.values.sorted { ($0.finishedAt ?? $0.startedAt ?? .distantPast, $0.id) > ($1.finishedAt ?? $1.startedAt ?? .distantPast, $1.id) }
    }

    /// The project item that names this repository.
    func matches(_ item: StackProjectItem) -> Bool {
        guard case .repository(let accountId, let host, let path) = item else { return false }
        return accountId == self.accountId && host == repository.host && path == repository.fullPath
    }
}

// MARK: - Store reviews

/// The synced customer reviews of both stores, as the Home's Recent Reviews
/// widget and Today's review cards read them (`StoreReviewsTodayProvider`).
enum NowStoreReviewsReader {

    /// - Parameter sharedApps: every stored `AppModel` when the caller
    ///   already read them; `nil` reads them here.
    static func rows(storage: PersistentStorable, context: TodayContext, sharedApps: [AppModel]? = nil) async -> [DashboardReview] {
        let accounts = context.accounts
        guard accounts.values.contains(where: { $0.providerType.category == .stores }) else { return [] }
        guard let reviews = try? await storage.fetchAll(CustomerReviewModel.self), !reviews.isEmpty else { return [] }
        let allApps: [AppModel]
        if let sharedApps { allApps = sharedApps } else { allApps = (try? await storage.fetchAll(AppModel.self)) ?? [] }
        let appStoreApps = HomeWidgetDataLoader.filterKnownAccounts(allApps.filter { !$0.isArchived }, accountsMap: accounts)
        let googlePlay = await HomeWidgetDataLoader.loadGooglePlaySources(
            storage: storage, accounts: accounts, requiring: .review, includesReleaseCaches: false
        )
        return DashboardEntryBuilder.reviews(reviews, appStoreApps: appStoreApps, googlePlaySources: googlePlay, accounts: accounts)
    }
}
