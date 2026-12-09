import Foundation
import WidgetKit

/// The three Home lists of both stores, as the in-app widgets build them.
struct DashboardLists: Equatable {
    var inReview: [DashboardEntry]
    var awaitingRelease: [DashboardEntry]
    var recentReviews: [DashboardReview]
    /// The stored accounts (every store), `nil` when they couldn't be read.
    /// Zero makes the home-screen widgets ask to connect an account.
    var accountCount: Int?
    /// Whether the widgets may show Google Play (preview, Android rows):
    /// `FeatureFlags.showsProvider(.googlePlay, accounts:)`, `nil` when the
    /// accounts couldn't be read.
    var showsGooglePlay: Bool? = nil
}

/// Writes the WidgetKit snapshot (plan H6, S6) from the same builders the
/// in-app widgets use, so the home-screen widgets draw the same rows for both
/// stores, then asks WidgetKit to reload.
enum WidgetDashboardSnapshotWriter {

    /// Rows kept per list: more than the large family can draw (6), so the
    /// "+N more" count stays exact through `inReviewCount` / `awaitingReleaseCount`.
    static let maxRows = 12
    static let maxReviews = 5

    /// Loads the three lists exactly like `InReviewWidget`, `AwaitingReleaseWidget`
    /// and `RecentReviewsWidget`.
    /// Every stored account's rows are kept, Google Play included whatever
    /// `googlePlayAccounts` says (it only gates adding new accounts).
    static func loadLists(storage: PersistentStorable, featureFlags: FeatureFlags = .shared) async throws -> DashboardLists {
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        let allApps: [AppModel] = try await storage.fetchAll(AppModel.self)
        let active = HomeWidgetDataLoader.filterKnownAccounts(allApps.filter { !$0.isArchived }, accountsMap: accounts)
        let phased = await HomeWidgetDataLoader.loadPhasedReleases(for: active, storage: storage)
        let playStatus = await HomeWidgetDataLoader.loadGooglePlaySources(
            storage: storage, accounts: accounts, requiring: .version, includesReleaseCaches: true
        )
        let playReviews = await HomeWidgetDataLoader.loadGooglePlaySources(
            storage: storage, accounts: accounts, requiring: .review, includesReleaseCaches: false
        )
        let reviews: [CustomerReviewModel] = try await storage.fetchAll(CustomerReviewModel.self)
        // Read apart from `accounts`, which is empty on a storage error too:
        // a failed read must never claim "no account".
        let storedAccounts: [AccountModel]? = try? await storage.fetchAll(AccountModel.self)
        return DashboardLists(
            inReview: DashboardEntryBuilder.merged(
                appStore: DashboardEntryBuilder.appStoreInReview(active, accounts: accounts),
                googlePlay: DashboardEntryBuilder.googlePlayInReview(playStatus)
            ),
            awaitingRelease: DashboardEntryBuilder.merged(
                appStore: DashboardEntryBuilder.appStoreAwaitingRelease(active, phasedByVersionId: phased, accounts: accounts),
                googlePlay: DashboardEntryBuilder.googlePlayAwaitingRelease(playStatus)
            ),
            recentReviews: DashboardEntryBuilder.reviews(
                reviews, appStoreApps: active, googlePlaySources: playReviews, accounts: accounts, limit: maxReviews
            ),
            accountCount: storedAccounts?.count,
            showsGooglePlay: storedAccounts.map { featureFlags.showsProvider(.googlePlay, accounts: $0) }
        )
    }

    static func snapshot(from lists: DashboardLists, generatedAt: Date = Date()) -> WidgetDashboardSnapshot {
        WidgetDashboardSnapshot(
            generatedAt: generatedAt,
            inReview: lists.inReview.prefix(maxRows).map(row),
            inReviewCount: lists.inReview.count,
            awaitingRelease: lists.awaitingRelease.prefix(maxRows).map(row),
            awaitingReleaseCount: lists.awaitingRelease.count,
            recentReviews: lists.recentReviews.prefix(maxReviews).map(review),
            accountCount: lists.accountCount
        )
    }

    static func row(_ entry: DashboardEntry) -> WidgetDashboardRow {
        WidgetDashboardRow(
            id: entry.id,
            name: entry.name,
            iconUrl: entry.iconUrl,
            platform: entry.platform,
            statusText: entry.statusText,
            statusColor: entry.statusColor,
            versionText: entry.versionText,
            progress: entry.progress,
            deepLink: DeepLink.app(accountId: entry.accountId, appId: entry.appId).url.absoluteString
        )
    }

    static func review(_ item: DashboardReview) -> WidgetDashboardReview {
        WidgetDashboardReview(
            id: item.id,
            appName: item.appName,
            iconUrl: item.iconUrl,
            platform: item.platform,
            rating: item.review.rating,
            title: item.review.title,
            body: item.review.body,
            createdDate: item.review.createdDate,
            hasResponse: item.review.hasResponse,
            deepLink: DeepLink.review(accountId: item.accountId, appId: item.appId, reviewId: item.review.id).url.absoluteString
        )
    }

    /// Rebuilds the snapshot, saves it and reloads the widget timelines. A
    /// failure keeps the previous snapshot (logged).
    /// - Parameter sharedDefaults: where the widgets' Google Play switch is
    ///   mirrored (`SharedFeatureFlags`); `nil` writes none.
    /// - Parameter projectsURL: where the project widget's snapshot goes
    ///   (`ProjectWidgetSnapshotWriter`, rewritten from the same lists).
    static func write(
        storage: PersistentStorable,
        to url: URL? = WidgetDashboardSnapshotStore.fileURL(),
        sharedDefaults: UserDefaults? = SharedFeatureFlags.appGroupDefaults,
        projectsURL: URL? = ProjectWidgetSnapshotStore.fileURL()
    ) async {
        do {
            let lists = try await loadLists(storage: storage)
            try WidgetDashboardSnapshotStore.save(snapshot(from: lists), to: url)
            // The project widget's status comes from the same lists.
            await ProjectWidgetSnapshotWriter.write(storage: storage, lists: lists, to: projectsURL, reloadsTimelines: false)
            // The extension can't read storage nor `FeatureFlags`: tell it
            // whether Google Play shows (flag ON, or a stored account).
            if let showsGooglePlay = lists.showsGooglePlay {
                SharedFeatureFlags.setGooglePlayAccountsEnabled(showsGooglePlay, defaults: sharedDefaults)
            }
            Log.print.info("[Widget] Snapshot written: \(lists.inReview.count) in review, \(lists.awaitingRelease.count) awaiting, \(lists.recentReviews.count) reviews")
        } catch {
            Log.print.error("[Widget] Snapshot write failed: \(error.localizedDescription)")
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
