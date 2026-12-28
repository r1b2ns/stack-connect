import Foundation

/// Removes an account together with the local data scoped to it.
///
/// Account deletion is reachable from several places (the accounts list's
/// swipe, an account's settings and Settings → "Delete All Accounts",
/// `AppDataResetter`, which then wipes everything else). They all go through this single cascade so a new account-scoped
/// model only has to be wired in once — keeping a copy per screen is how reply
/// templates ended up orphaned after their account was deleted.
///
/// What is removed, in this order:
/// 1. the account's apps (`"<accountId>.<appId>"`) and those apps' versions
///    (`"version.<versionId>"`);
/// 2. the account's reply templates (`ReplyTemplateModel.id`) — templates of
///    other accounts are left untouched — and App Detail's remembered Offer
///    Codes answers (`OfferCodesAvailabilityRecord`);
/// 3. the account's cached Google Play app list
///    (`GooglePlayAppItem.cacheKey(accountId:)`, a no-op for other providers);
/// 4. the account's per-app Google Play caches — app details, store listings,
///    tracks, reviews, release summaries and when each versionCode was first
///    seen (`GooglePlayAppScopedCache`), found by `accountId` so
///    apps that left the cached list are covered too;
/// 5. for Google Play, the reviews the Home sync cached for the account's apps
///    (kept when another Play account still lists the package) and the review
///    rotation cursor;
/// 6. for Google Play, the cached users of the developer account
///    (`GooglePlayUsersCache`, `googleplay-users.<accountId>`: e-mail addresses);
///    for a code host (GitHub, GitLab, Azure DevOps), its cached repository
///    list and row summaries (`CodeRepositoryListCache`, `coderepos.<accountId>`)
///    and Today's snapshots (`CodeHostRepositorySnapshot`,
///    `CodeHostAccountSnapshot`, `codehost.<accountId>.*`), its pending
///    pull request reviews and viewed files (`CodeReviewDraftStore`) and
///    when its pull requests were last opened (`PullRequestCommentsReadStore`);
/// 7. the account's normalized records (`NormalizedStore.deleteAll(accountId:)`,
///    every registered category model), its record annotations
///    (`AnnotationStore.deleteAll(accountId:)`) and any other row tagged with
///    the account (`deleteAllRecords(accountId:)`);
/// 8. Today's delivery builds of the account (`DeliveryTestFlightBuilds`,
///    `DeliveryAppDistributionReleases`), its certificates and profiles
///    (`AppleSigningAssetsSnapshot`), Today's service snapshots of the
///    account (`ServiceSnapshotEntry`), then its items in every project
///    (`StackProjectStore.removeItems(ofAccount:)`): only the links go, the
///    projects stay, even when left empty;
/// 9. for a code host, the webhooks of its repositories turned on in
///    Settings › Push, on the
///    relay first, then on the host (with its token, still stored), best
///    effort, plus the relay hooks of its repositories the device list
///    lost track of (`CIPushSubscriptionManaging.removeAll(of:repositories:)`,
///    given the repository list read before step 6 drops it); for an App Store
///    Connect account, the webhooks of its apps turned on in Settings ›
///    Push › App Store Connect, on App Store Connect (with its key, still
///    stored) and on the relay, best effort
///    (`AppStorePushManaging.removeAll(of:)`);
/// 10. the `AccountModel` itself (`account.id`);
/// 11. the keychain credentials (`"credentials.<accountId>"`), a code host's
///    personal access token included (`CodeHostCredentials`);
/// 12. for an account signed in with Google, its Google login (revoked at
///    Google, best effort, and deleted from the Keychain) once no other
///    account uses it (`GoogleLoginReferences`);
/// 13. for an account signed in with an Apple ID, the Apple ID's shared
///    session item (`appleSession.{appleId}`) and its expiry mark once no
///    other account uses it (`AppleSessionReferences`).
///
/// Then posts `AccountsChange` so account-derived state (analytics user
/// properties) is recomputed, whichever screen deleted the account.
///
/// Progress: `progress` receives the plan (the user-facing steps that apply,
/// `AccountDeletionPlan`, once the reads are done) and each step's state, so
/// the account deletion screen (`AccountDeletionSession`) can follow the
/// real phases above, grouped. The returned `AccountDeletionResult` counts
/// what went and lists the webhooks the best effort steps left behind.
///
/// Error semantics:
/// - Reads propagate. They all run before anything is deleted, so a failed read
///   leaves storage untouched and the caller can simply retry.
/// - Deleting child items (versions, apps, templates, the Play caches) is
///   best-effort: one failure does not stop the cascade.
/// - Deleting the `AccountModel` propagates. When it fails the keychain
///   credentials are kept, so the still-stored account remains usable.
/// - The step running when an error propagates is reported `.failed`.
///
/// `@MainActor` because every caller is a `@MainActor` ViewModel and `KeyStorable`
/// is not `Sendable`: isolating the helper keeps the keychain on the caller's
/// actor instead of sending it across isolation domains.
@MainActor
enum AccountCascadeDeleter {

    @discardableResult
    static func delete(
        _ account: AccountModel,
        storage: PersistentStorable,
        keychain: KeyStorable,
        googleAuth: (any GoogleAuthServicing)? = nil,
        appleSessionStatus: AppleSessionStatusTracking = AppleSessionStatusStore.shared,
        ciPushSubscriptions: (any CIPushSubscriptionManaging)? = CIPushSubscriptionService.forAccountDeletion,
        appStorePush: (any AppStorePushManaging)? = AppStorePushService.forAccountDeletion,
        googlePlayRevenue: (any GooglePlayRevenueAlertManaging)? = GooglePlayRevenueAlertService.forAccountDeletion,
        progress: AccountDeletionProgressHandler? = nil
    ) async throws -> AccountDeletionResult {
        var current: AccountDeletionStep = .preparing
        func begin(_ step: AccountDeletionStep) {
            current = step
            progress?(.step(step, .active))
        }
        func finish(_ step: AccountDeletionStep, _ state: AccountDeletionStepState = .done) {
            progress?(.step(step, state))
        }
        do {
            return try await run(
                account, storage: storage, keychain: keychain, googleAuth: googleAuth,
                appleSessionStatus: appleSessionStatus, ciPushSubscriptions: ciPushSubscriptions,
                appStorePush: appStorePush, googlePlayRevenue: googlePlayRevenue,
                progress: progress, begin: begin, finish: finish
            )
        } catch {
            finish(current, .failed)
            throw error
        }
    }

    // swiftlint:disable:next function_body_length function_parameter_count
    private static func run(
        _ account: AccountModel,
        storage: PersistentStorable,
        keychain: KeyStorable,
        googleAuth: (any GoogleAuthServicing)?,
        appleSessionStatus: AppleSessionStatusTracking,
        ciPushSubscriptions: (any CIPushSubscriptionManaging)?,
        appStorePush: (any AppStorePushManaging)?,
        googlePlayRevenue: (any GooglePlayRevenueAlertManaging)?,
        progress: AccountDeletionProgressHandler?,
        begin: (AccountDeletionStep) -> Void,
        finish: (AccountDeletionStep, AccountDeletionStepState) -> Void
    ) async throws -> AccountDeletionResult {
        var result = AccountDeletionResult()
        begin(.preparing)

        // Read before the credentials go.
        let googleLoginId = GoogleLoginReferences.loginId(of: account, keychain: keychain)
        let appleSession = AppleSessionReferences.reference(of: account, keychain: keychain)

        let accountApps = try await storage.fetchAll(AppModel.self)
            .filter { $0.accountId == account.id }

        // Versions are read once (not once per app) and only when there is an
        // app to match them against — an account without apps never needed them.
        var versionsByAppId: [String: [AppStoreVersionModel]] = [:]
        if !accountApps.isEmpty {
            let allVersions = try await storage.fetchAll(AppStoreVersionModel.self)
            versionsByAppId = Dictionary(grouping: allVersions, by: \.appId)
        }

        let accountTemplates = try await storage.fetchAll(ReplyTemplateModel.self)
            .filter { $0.accountId == account.id }

        let offerCodesAnswers = try await storage.fetchAll(OfferCodesAvailabilityRecord.self)
            .filter { $0.accountId == account.id }

        // The code host's repository list, read before it goes: the relay
        // hooks of its repositories go with the account even when the push
        // subscription list lost track of them (step 9).
        let codeRepositories: [CodeRepository] = account.providerType.codeHost == nil ? [] :
            await CodeRepositoryListCache.stored(accountId: account.id, storage: storage)?.repositories ?? []

        // Today's code host snapshots (`codehost.<accountId>.*`).
        let codeHostSnapshotIds: [String] = account.providerType.codeHost == nil ? [] :
            try await storage.fetchAll(CodeHostRepositorySnapshot.self)
                .filter { $0.accountId == account.id }
                .map(\.storageId)

        // Only Google Play accounts own per-app Play caches.
        let googlePlayCacheDeletions: [() async -> Void]
        if account.providerType == .googlePlay {
            googlePlayCacheDeletions = try await
                scopedCacheDeletions(GooglePlayAppDetailsCache.self, accountId: account.id, storage: storage)
                + scopedCacheDeletions(GooglePlayStoreListingsCache.self, accountId: account.id, storage: storage)
                + scopedCacheDeletions(GooglePlayTracksCache.self, accountId: account.id, storage: storage)
                + scopedCacheDeletions(GooglePlayReviewsCache.self, accountId: account.id, storage: storage)
                + scopedCacheDeletions(GooglePlayReleaseSummariesCache.self, accountId: account.id, storage: storage)
                + scopedCacheDeletions(GooglePlayVersionCodesSeenCache.self, accountId: account.id, storage: storage)
                + scopedCacheDeletions(GooglePlayRolloutSnapshot.self, accountId: account.id, storage: storage)
        } else {
            googlePlayCacheDeletions = []
        }

        // For the plan only (best effort, never stops the cascade): what the
        // screen counts, whether push webhooks are on, and whether a sign-in
        // goes with the account.
        let pushTargetCount = await pushTargetCount(
            of: account, ciPushSubscriptions: ciPushSubscriptions,
            appStorePush: appStorePush, googlePlayRevenue: googlePlayRevenue
        )
        let otherAccounts = ((try? await storage.fetchAll(AccountModel.self)) ?? []).filter { $0.id != account.id }
        var signOut: AccountDeletionPlan.SignOut?
        if let googleLoginId, GoogleLoginReferences.accounts(using: googleLoginId, in: otherAccounts, keychain: keychain).isEmpty {
            signOut = .google
        } else if let appleSession,
                  AppleSessionReferences.accounts(using: appleSession.appleId, in: otherAccounts, keychain: keychain).isEmpty {
            signOut = .appleId
        }
        switch account.providerType {
        case .apple:
            result.itemCount = accountApps.count
            result.versionCount = accountApps.reduce(0) { $0 + (versionsByAppId[$1.id]?.count ?? 0) }
        case .googlePlay:
            let packages = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))) ?? []
            result.itemCount = max(packages.count, accountApps.count)
        case .github, .gitlab, .azureDevOps:
            result.itemCount = codeRepositories.count
        case .firebase:
            result.itemCount = accountApps.count
        }
        progress?(.planned(AccountDeletionPlan(
            steps: AccountDeletionPlan.steps(for: account.providerType, hasPush: pushTargetCount > 0, signOut: signOut),
            itemCount: result.itemCount,
            versionCount: result.versionCount,
            pushTargetCount: pushTargetCount,
            signOut: signOut
        )))
        finish(.preparing, .done)

        begin(.removingItems)
        for app in accountApps {
            for version in versionsByAppId[app.id] ?? [] {
                try? await storage.delete(AppStoreVersionModel.self, id: "version.\(version.id)")
            }
            try? await storage.delete(AppModel.self, id: "\(account.id).\(app.id)")
        }
        finish(.removingItems, .done)

        begin(.clearingCache)
        for template in accountTemplates {
            try? await storage.delete(ReplyTemplateModel.self, id: template.id)
        }
        for answer in offerCodesAnswers {
            try? await storage.delete(OfferCodesAvailabilityRecord.self, id: answer.storageId)
        }

        // Before the app list goes: it names the packages whose reviews to drop.
        if account.providerType == .googlePlay {
            await deleteGooglePlayDashboardData(of: account, storage: storage)
        }

        try? await storage.delete(
            [GooglePlayAppItem].self,
            id: GooglePlayAppItem.cacheKey(accountId: account.id)
        )

        for deletion in googlePlayCacheDeletions {
            await deletion()
        }

        if account.providerType == .googlePlay {
            try? await storage.delete(GooglePlayUsersCache.self, id: GooglePlayUsersCache.cacheKey(accountId: account.id))
        }

        if account.providerType.codeHost != nil {
            try? await storage.delete(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
            for id in codeHostSnapshotIds {
                try? await storage.delete(CodeHostRepositorySnapshot.self, id: id)
            }
            try? await storage.delete(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
            // Pull request reviews: the pending reviews (comments, summary)
            // and the viewed files of the account's pull requests.
            await CodeReviewDraftStore(storage: storage).removeAll(accountId: account.id)
            // When each pull request was last opened ("New since your last
            // visit").
            await PullRequestCommentsReadStore(storage: storage).removeAll(accountId: account.id)
        }

        // Best effort, like the other child deletions.
        do {
            try await NormalizedStore(storage: storage).deleteAll(accountId: account.id)
            // The account's annotations go with it (they mean nothing
            // without its records).
            try await AnnotationStore(storage: storage).deleteAll(accountId: account.id)
            // Every other row tagged with the account: record types missing
            // from `NormalizedRecordTypes` (removed, or written by a newer
            // core) are covered too.
            try await storage.deleteAllRecords(accountId: account.id)
        } catch {
            Log.print.error("[AccountCascadeDeleter] Normalized records cleanup failed: \(error.localizedDescription, privacy: .public)")
        }

        // Best effort: Today's delivery builds of the account
        // (`delivery.testflight.*`, `delivery.appdistribution.*`).
        for entry in ((try? await storage.fetchAll(DeliveryTestFlightBuilds.self)) ?? []) where entry.accountId == account.id {
            try? await storage.delete(DeliveryTestFlightBuilds.self, id: entry.storageId)
        }
        for entry in ((try? await storage.fetchAll(DeliveryAppDistributionReleases.self)) ?? []) where entry.accountId == account.id {
            try? await storage.delete(DeliveryAppDistributionReleases.self, id: entry.storageId)
        }
        // Best effort: Today's certificates and profiles (`today.signing.<accountId>`).
        if account.providerType == .apple {
            try? await storage.delete(AppleSigningAssetsSnapshot.self, id: AppleSigningAssetsSnapshot.storageId(accountId: account.id))
        }

        // Best effort: Today's service snapshots of the account
        // (`ServiceSnapshotEntry`, `servicesnapshot.<key>`).
        let snapshots = ((try? await storage.fetchAll(ServiceSnapshotEntry.self)) ?? [])
            .filter { $0.accountId == account.id }
        for entry in snapshots {
            try? await storage.delete(ServiceSnapshotEntry.self, id: ServiceSnapshotEntry.storageId(key: entry.key))
        }
        finish(.clearingCache, .done)

        // Best effort: the account's items in every project. A leftover link is hidden and cleaned by the project
        // screen anyway.
        begin(.unlinkingProjects)
        do {
            result.projectLinksRemoved = try await StackProjectStore.store(for: storage).removeItems(ofAccount: account.id)
            finish(.unlinkingProjects, .done)
        } catch {
            Log.print.error("[AccountCascadeDeleter] Project items cleanup failed: \(error.localizedDescription, privacy: .public)")
            finish(.unlinkingProjects, .warning)
        }

        // Best effort, before the token goes: the repositories' webhooks
        // (host and relay), so no run of a deleted account reaches the lock
        // screen.
        begin(.turningOffPush)
        var push = PushHookRemovalReport.none
        if account.providerType.codeHost != nil, let ciPushSubscriptions {
            push = push + (await ciPushSubscriptions.removeAll(of: account, repositories: codeRepositories))
        }
        // Same for an App Store Connect account's apps (webhook, relay hook,
        // App Group directory entry).
        if account.providerType == .apple, let appStorePush {
            push = push + (await appStorePush.removeAll(of: account))
        }
        // And a Google Play account's revenue alerts (Pub/Sub subscription,
        // relay hook, App Group directory entry), while its key is there.
        if account.providerType == .googlePlay, let googlePlayRevenue {
            push = push + (await googlePlayRevenue.removeAll(of: account))
        }
        result.webhookCount = push.total
        result.leftovers = push.leftovers
        if !push.leftovers.isEmpty {
            Log.print.notice("[AccountCascadeDeleter] \(push.leftovers.count) of \(push.total) webhooks left on the provider")
        }
        finish(.turningOffPush, push.leftovers.isEmpty ? .done : .warning)

        begin(.removingAccount)
        try await storage.delete(AccountModel.self, id: account.id)
        finish(.removingAccount, .done)

        begin(.deletingCredentials)
        keychain.removeObject(forKey: "credentials.\(account.id)")
        result.credentialsDeleted = true
        finish(.deletingCredentials, .done)

        begin(.signingOut)
        if let googleLoginId {
            await releaseGoogleLoginIfUnused(googleLoginId, storage: storage, keychain: keychain, googleAuth: googleAuth)
        }
        // Best effort, like the Google login: when the remaining accounts
        // can't be read the session is kept, so no account loses it by mistake.
        if let appleSession, let remaining = try? await storage.fetchAll(AccountModel.self) {
            AppleSessionReferences.releaseSessionIfUnused(
                appleSession.appleId,
                remaining: remaining,
                keychain: keychain,
                status: appleSessionStatus
            )
        }
        finish(.signingOut, .done)
        AccountsChange.post()
        return result
    }

    /// How many repositories or apps of `account` have push webhooks on
    /// (Settings › Push). Reads the device lists only.
    private static func pushTargetCount(
        of account: AccountModel,
        ciPushSubscriptions: (any CIPushSubscriptionManaging)?,
        appStorePush: (any AppStorePushManaging)?,
        googlePlayRevenue: (any GooglePlayRevenueAlertManaging)?
    ) async -> Int {
        switch account.providerType {
        case .github, .gitlab, .azureDevOps:
            guard let ciPushSubscriptions else { return 0 }
            return await ciPushSubscriptions.subscriptions().filter { $0.accountId == account.id }.count
        case .apple:
            guard let appStorePush else { return 0 }
            return await appStorePush.entries().filter { $0.accountId == account.id }.count
        case .googlePlay:
            guard let googlePlayRevenue else { return 0 }
            return await googlePlayRevenue.entries().filter { $0.accountId == account.id }.count
        case .firebase:
            return 0
        }
    }

    /// Signs the Google login out (plan G6: sign-out revokes the grant) when
    /// the deleted account was the last one using it. Best effort: when the
    /// remaining accounts can't be read the login is kept, so no account
    /// loses its sign-in by mistake.
    private static func releaseGoogleLoginIfUnused(
        _ loginId: String,
        storage: PersistentStorable,
        keychain: KeyStorable,
        googleAuth: (any GoogleAuthServicing)?
    ) async {
        guard let remaining = try? await storage.fetchAll(AccountModel.self) else { return }
        guard GoogleLoginReferences.accounts(using: loginId, in: remaining, keychain: keychain).isEmpty else { return }
        await (googleAuth ?? GoogleAuthService.shared).signOut(loginId: loginId)
    }

    /// Removes the Play reviews the Home sync cached for this account's apps
    /// (`review.{packageName}.{reviewId}`, plan H4) and its review rotation
    /// cursor and quota cooldown. A package another Google Play account still lists keeps its
    /// reviews: the review cache is keyed by package, not by account.
    /// Best-effort, like the other child deletions.
    private static func deleteGooglePlayDashboardData(of account: AccountModel, storage: PersistentStorable) async {
        try? await storage.delete(GooglePlayReviewRotation.self, id: GooglePlayReviewRotation.storageId(accountId: account.id))
        try? await storage.delete(GooglePlayQuotaCooldown.self, id: GooglePlayQuotaCooldown.storageId(accountId: account.id))
        await GooglePlayReleaseAlertsSettingsStore(storage: storage).remove(accountId: account.id)

        guard let packages = try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id)),
              !packages.isEmpty else { return }
        let otherAccounts = ((try? await storage.fetchAll(AccountModel.self)) ?? [])
            .filter { $0.providerType == .googlePlay && $0.id != account.id }
        var keptPackages = Set<String>()
        for other in otherAccounts {
            let list = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: other.id))) ?? []
            keptPackages.formUnion(list.map(\.packageName))
        }
        let removable = Set(packages.map(\.packageName)).subtracting(keptPackages)
        guard !removable.isEmpty else { return }
        let reviews = (try? await storage.fetchAll(CustomerReviewModel.self)) ?? []
        for review in reviews {
            guard let appId = review.appId, removable.contains(appId) else { continue }
            try? await storage.delete(CustomerReviewModel.self, id: CustomerReviewModel.storageId(appId: appId, reviewId: review.id))
        }
    }

    /// Reads every `Entry` of `accountId` now (so a read failure propagates
    /// before anything is deleted) and returns one best-effort deletion per entry.
    private static func scopedCacheDeletions<Entry: GooglePlayAppScopedCache>(
        _ type: Entry.Type,
        accountId: String,
        storage: PersistentStorable
    ) async throws -> [() async -> Void] {
        try await storage.fetchAll(Entry.self)
            .filter { $0.accountId == accountId }
            .map { entry in
                let id = entry.cacheKey
                return { try? await storage.delete(Entry.self, id: id) }
            }
    }
}
