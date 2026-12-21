import Foundation

// MARK: - Section

/// The sections of Today, in screen order (plan `today.md` §9 rule 1). The
/// "All apps and accounts" row always closes the feed and is not a section.
enum TodaySection: Int, CaseIterable, Hashable, Sendable {
    /// Something moving right now: a version in App Review, a staged
    /// rollout, a build processing.
    case live
    /// Something the user should act on: a rejection, a low rating without
    /// a reply, a build that failed processing.
    case attention
    /// The few numbers each account already gives, in a 2-column grid.
    case numbers
    /// What happened recently: a TestFlight build ready, a Remote Config
    /// publish.
    case activity
    /// New customer reviews of both stores (a carousel).
    case reviews

    /// The most cards the section's widget shows on Now: 4 for every list
    /// widget (plan `now-tab.md` §1, decided 2026-12-17); the numbers grid
    /// keeps its 6 tiles.
    var limit: Int {
        switch self {
        case .live, .attention, .activity, .reviews: return NowWidgetLayout.listItemLimit
        case .numbers:                               return 6
        }
    }

    /// List widgets end with "See all · N" (the total), whatever the count;
    /// Numbers is a summary and has none.
    var allowsSeeAll: Bool { NowWidgetKind(section: self).isList }

    /// Cards of Live and Needs attention can be swiped away (plan
    /// `now-tab.md` §3); the others can't.
    var isDismissible: Bool { self == .live || self == .attention }

    /// Whether a card of the section can be marked "new" (§9 rule 7). Numbers
    /// are always current, never new.
    var marksNew: Bool { self != .numbers }

    /// Which card survives when the same event reaches two sections (§9 rule
    /// 6): Needs attention first, so an item there is never repeated in
    /// Activity or New reviews. Lower wins.
    var dedupeRank: Int {
        switch self {
        case .attention: return 0
        case .live:      return 1
        case .reviews:   return 2
        case .activity:  return 3
        case .numbers:   return 4
        }
    }

    /// The `section` analytics parameter.
    var analyticsValue: String {
        switch self {
        case .live:      return "live"
        case .attention: return "attention"
        case .numbers:   return "numbers"
        case .activity:  return "activity"
        case .reviews:   return "reviews"
        }
    }
}

// MARK: - Source

/// Who brought a card: the account type and account, for the provider badge,
/// the failed-account row and dedupe.
struct TodaySource: Hashable, Sendable {
    let provider: ProviderType
    let accountId: String
}

// MARK: - Card

/// One card of Today. Built from stored data by a `TodayCardProviding`;
/// never stored itself (plan `today.md` §4).
struct TodayCard: Identifiable, Hashable {
    /// Stable across loads, so "seen" survives relaunches:
    /// `asc.release.<account>.<app>.<platform>.<version>`, `review.<app>.<id>`…
    let id: String
    let section: TodaySection
    /// Inside the section: higher first, then newer (§9 rule 3).
    let priority: Int
    /// When the thing happened (sorting, "new since").
    let date: Date
    let source: TodaySource
    /// The same event seen through two paths shows once (§9 rule 6).
    let dedupeKey: String?
    let content: TodayCardContent
    var destination: TodayDestination
    /// The dedupe keys of cards this one stands in for, whatever their
    /// section: a delivery replaces the plain pipeline card of its run and
    /// the TestFlight build card of its target (§9 rule 6).
    var supersedes: Set<String> = []
    /// A line the card adds about another card's cause: a low review that
    /// may come from a crash spike (`TodayCrashSpikeReviewLinker`).
    var hint: TodayCardHint? = nil

    /// Its section allows hiding cards and its content does too.
    var isDismissible: Bool { section.isDismissible && content.isDismissible }
}

/// What a card says about another card's cause.
enum TodayCardHint: Hashable {
    /// The review may be about the crash spike of `appVersion`.
    case relatedCrashSpike(appVersion: String)
}

// MARK: - Content

/// What a card says. Semantic data only: the Today module turns it into
/// titles, icons and colours.
enum TodayCardContent: Hashable {
    /// A store release row of either store (`DashboardEntry`, the same rows
    /// as the Home In Review / Awaiting Release widgets).
    case release(TodayReleaseKind, DashboardEntry)
    /// The latest TestFlight build of an App Store app (service snapshot
    /// cache, `TodayServiceSnapshotRefresher`).
    case testFlightBuild(TodayTestFlightBuild)
    /// A customer review of either store without a reply.
    case review(DashboardReview)
    /// A Firebase project's Remote Config template published recently.
    case remoteConfigPublished(TodayRemoteConfigPublish)
    /// One tile of the numbers grid.
    case metric(TodayMetric)
    /// A CI run of a watched repository: running or queued (Live, with its
    /// stages, whether or not it delivers to a store), the latest of its
    /// workflow and branch failed (Needs attention) or finished (Activity).
    case pipelineRun(TodayPipelineRun)
    /// A tag that appeared on a watched repository (Activity).
    case codeTag(TodayCodeTag)
    /// The recent comments of one pull / merge request, grouped (Activity).
    case pullRequestComments(TodayPullRequestComments)
    /// A push (one author's pushes to one branch folded), merge, opened
    /// pull request, tag or release of a watched repository (Activity).
    case codeActivity(TodayCodeActivity)
    /// A CI run's build in a store (phase 4, §7): processing, ready, or
    /// failed processing. While CI runs, the run's own card shows it.
    case delivery(Delivery)
    /// An App Store Connect certificate expiring soon, or expired while
    /// profiles still reference it (Needs attention, phase 5).
    case certificateExpiry(TodayCertificateExpiry)
    /// An app version whose users crash clearly more than the version
    /// before it (Needs attention, phase 5).
    case crashSpike(TodayCrashSpike)
    /// An account whose personal sign-in (Apple ID, Google) must be done
    /// again (Needs attention, `TodaySignInCards`).
    case signInRequired(TodaySignInRequired)

    /// A card the user may hide (Needs attention, Live). A sign-in to redo
    /// never is: it leaves only once the account works again.
    var isDismissible: Bool {
        if case .signInRequired = self { return false }
        return true
    }

    /// The `kind` analytics parameter (fixed values, never user data).
    var analyticsKind: String {
        switch self {
        case .release(let kind, _):      return kind.rawValue
        case .testFlightBuild(let build): return build.state.analyticsKind
        case .review(let review):        return TodayReviewRules.isLowRating(review.review) ? "low_rating_review" : "review"
        case .remoteConfigPublished:     return "remote_config_published"
        case .metric(let metric):        return metric.kind.rawValue
        case .pipelineRun(let item):
            switch item.run.status {
            case .running:  return "pipeline_running"
            case .queued:   return "pipeline_queued"
            case .failed:   return "pipeline_failed"
            case .succeeded, .cancelled, .skipped, .neutral: return "pipeline_finished"
            }
        case .codeTag:                   return "code_tag"
        case .pullRequestComments:       return "pull_request_comments"
        case .codeActivity(let item):
            switch item.event.kind {
            case .push:              return "code_push"
            case .merge:             return "code_merge"
            case .pullRequestOpened: return "pull_request_opened"
            case .tag:               return "code_tag"
            case .release:           return "code_release"
            case .comment:           return "pull_request_comments"
            }
        case .delivery(let delivery):    return "delivery_\(delivery.state.analyticsValue)"
        case .certificateExpiry(let item): return item.isExpired ? "certificate_expired" : "certificate_expiring"
        case .crashSpike:                return "crash_spike"
        case .signInRequired:            return "sign_in_required"
        }
    }
}

/// The store release cards.
enum TodayReleaseKind: String, Hashable, Sendable {
    /// Waiting for, or in, the store's review (App Store, Google Play).
    case inReview = "version_in_review"
    /// Refused by the store's review: Needs attention.
    case rejected = "version_rejected"
    /// Approved, waiting for the developer (or a phased release running).
    case awaitingRelease = "awaiting_release"
    /// A Google Play staged rollout in progress (or halted).
    case rollout = "rollout"
}

/// The latest TestFlight build of one app, as Today's service snapshots
/// cache it.
struct TodayTestFlightBuild: Hashable {
    enum State: Hashable {
        case processing
        case ready
        case failed

        var analyticsKind: String {
            switch self {
            case .processing: return "testflight_processing"
            case .ready:      return "testflight_ready"
            case .failed:     return "testflight_failed"
            }
        }
    }

    let appName: String
    let iconUrl: String?
    let platform: DashboardPlatform?
    /// Marketing version ("2.5.0").
    let version: String?
    /// Build number ("412").
    let buildNumber: String?
    let state: State
}

/// A CI run of a watched repository, with what the card and the run detail
/// need.
struct TodayPipelineRun: Hashable {
    let run: CodePipelineRun
    let repository: CodeRepository
    let accountId: String
    /// A live run's stages (or jobs) as the sync stored them; `nil` for a
    /// finished run or when unknown (the card's strip is indeterminate).
    var progress: CodePipelineRunProgress? = nil
}

/// A tag that appeared on a watched repository.
struct TodayCodeTag: Hashable {
    let tag: CodeTag
    let repository: CodeRepository
}

/// The recent comments of one pull / merge request.
struct TodayPullRequestComments: Hashable {
    let target: TodayPullRequestTarget
    /// Newest first; never empty.
    let comments: [CodeComment]

    var latest: CodeComment? { comments.first }
}

/// One activity event of a watched repository.
struct TodayCodeActivity: Hashable {
    /// The newest of the folded ones.
    let event: CodeActivityEvent
    let repository: CodeRepository
    /// Pushes folded into this card (same branch and author); 1 otherwise.
    let count: Int
}

/// One pull / merge request of a watched repository, as the PR comments
/// screen opens it (its comments and details are read from the stored
/// snapshot).
struct TodayPullRequestTarget: Hashable {
    let repository: CodeRepository
    let accountId: String
    let number: Int
    /// The title known when the card was built (the stored pull request
    /// may be gone once merged).
    let title: String?

    /// The key the screen remembers its last opening under.
    var readKey: String { Self.readKey(accountId: accountId, repository: repository, number: number) }

    /// The key a pull request's last opening is remembered under, shared by
    /// the comments screen and the pull request detail ("New since your last
    /// visit"). Must never change once shipped.
    static func readKey(accountId: String, repository: CodeRepository, number: Int) -> String {
        "\(accountId).\(repository.id).\(number)"
    }
}

extension CodeHostKind {
    /// "#42" (GitHub) or "!42" (GitLab, Azure DevOps), as each host writes a
    /// pull / merge request's number.
    func pullRequestReference(_ number: Int) -> String {
        self == .github ? "#\(number)" : "!\(number)"
    }
}

/// An App Store Connect certificate about to expire (or expired) and the
/// provisioning profiles that depend on it.
struct TodayCertificateExpiry: Hashable {
    let certificate: CertificateModel
    let expiresAt: Date
    let isExpired: Bool
    /// Calendar days from the card's build to the expiration: 0 today,
    /// negative for the days since it expired.
    let daysLeft: Int
    /// The profiles that depend on it (`AppleSigningDependency`), by name.
    let dependentProfileNames: [String]

    var dependentProfiles: Int { dependentProfileNames.count }
}

/// A crash spike of one Firebase project's app version
/// (`CrashSpikeDetector`).
struct TodayCrashSpike: Hashable {
    let projectName: String
    let spike: CrashSpike
    /// The first day of the window the spike was measured over.
    let windowStart: Date
    /// The store apps whose low reviews may be about it (review `appId`:
    /// App Store app ids, Google Play package names), for its platform.
    var linkedAppIds: Set<String> = []

    var platform: DashboardPlatform? { DashboardPlatform(raw: spike.platform) }
}

/// The store apps one Firebase project reaches, per store: by bundle ID /
/// package name.
struct TodayStoreAppLinks: Hashable {
    /// App Store app ids.
    var appStore: Set<String> = []
    /// Google Play package names.
    var googlePlay: Set<String> = []

    /// The apps of a GA4 platform ("iOS", "Android"): none for the web.
    func appIds(forPlatform platform: String) -> Set<String> {
        switch DashboardPlatform(raw: platform) {
        case .android: return googlePlay
        case nil:      return []
        default:       return appStore
        }
    }
}

/// A Remote Config publish of one Firebase project.
struct TodayRemoteConfigPublish: Hashable {
    let projectName: String
    let versionNumber: String?
    let parameterCount: Int
}

// MARK: - Metric

/// The numbers of the grid (plan `today.md` §5). Downloads are the latest
/// weekly App Store report ("Last 7 days"): there are no daily numbers yet.
enum TodayMetricKind: String, CaseIterable, Hashable, Sendable {
    case downloads = "metric_downloads"
    case averageRating = "metric_average_rating"
    case activeNow = "metric_active_now"
    case users = "metric_users"
    case crashFreeUsers = "metric_crash_free_users"
    /// Open pull / merge requests of the watched repositories.
    case openPullRequests = "metric_open_pull_requests"
    /// CI runs of the watched repositories in the last 24 hours.
    case pipelines = "metric_pipelines_24h"
}

/// What a number is made of, shown under it.
enum TodayMetricBreakdown: Hashable {
    /// Open pull requests asking the token's owner to review.
    case awaitingReview(Int)
    /// Runs by outcome.
    case pipelines(succeeded: Int, failed: Int, running: Int)
}

struct TodayMetric: Hashable {
    let kind: TodayMetricKind
    /// Units, an average rating (1…5) or a ratio (0…1) for crash-free users.
    let value: Double
    /// What the number covers: a Firebase project's name; `nil` for totals
    /// across accounts.
    let scope: String?
    /// How many items the number is made of (reviews of the average); `nil`
    /// when not meaningful.
    let sampleCount: Int?
    var breakdown: TodayMetricBreakdown? = nil
}

// MARK: - Destination

/// Where a card leads: an existing screen, through `HomeCoordinator`.
enum TodayDestination: Hashable {
    /// The app's detail in its own store (App Store or Google Play).
    case app(DashboardTarget, accountId: String, account: AccountModel?)
    /// Review Detail (reply flow, templates), with the crash spike the
    /// review may be about.
    case review(DashboardReview, crashSpikeVersion: String? = nil)
    /// The app's TestFlight screen.
    case testFlight(appId: String, accountId: String)
    /// A Firebase project's Analytics dashboard.
    case analytics(HomeWidgetFirebaseTarget)
    /// A Firebase project's Remote Config.
    case remoteConfig(HomeWidgetFirebaseTarget)
    /// A CI run's detail (jobs, failing step).
    case pipelineRun(run: CodePipelineRun, repository: CodeRepository, accountId: String)
    /// A repository's detail.
    case codeRepository(CodeRepository, accountId: String)
    /// A pull / merge request's comments (read only).
    case pullRequestComments(TodayPullRequestTarget)
    /// A delivery's tracker (its stages, read only).
    case delivery(Delivery)
    /// A certificate's detail (download, revoke).
    case certificate(CertificateModel, accountId: String)
    /// Every Activity card, grouped by day ("See all"). `newSince`: what
    /// happened after it is new (Today's previous opening).
    case allActivity(newSince: Date?)
    /// Every review of both stores.
    case allReviews
    /// The unified accounts list (the screen of Settings › Accounts): Now's
    /// "All apps and accounts".
    case accountsList
    /// A Now widget's full list. `newSince`: what happened after it is new
    /// (Now's previous opening), as on Now.
    case nowWidgetList(NowWidgetKind, newSince: Date?)
    /// The CI runs Numbers' Pipelines tile counts (last 24 hours, every
    /// watched repository), newest first.
    case nowPipelineRuns
    /// Every app and account (`HomeRoute.allAppsAndAccounts`): Numbers'
    /// title and Downloads, until a per-app numbers screen exists (Q14).
    case allApps
    /// A Firebase project's Growth metrics (active users); the Analytics
    /// dashboard when the project has no Growth record yet.
    case growthMetrics(HomeWidgetFirebaseTarget)
    /// The repositories of the code host accounts a number covers: the
    /// account's repository list when there is one account, the Accounts
    /// list otherwise (open pull requests, pipelines of the last 24 hours).
    case codeRepositories(accountIds: Set<String>)
    /// An App Store version's detail (Release radar).
    case appStoreVersion(AppStoreVersionModel, accountId: String)
    /// An App Store app's review submissions: a rejected version (its review
    /// submission is not stored, so the list it is in).
    case submissions(appId: String, appName: String, accountId: String)
    /// A Google Play release's detail on its track (Release radar).
    case googlePlayRelease(app: GooglePlayAppItem, track: String, release: GooglePlayReleaseModel, accountId: String)
    /// A Google Play app's tracks: a release the tracks cache doesn't hold.
    case googlePlayTracks(app: GooglePlayAppItem, accountId: String)
    /// A TestFlight feedback's detail (Beta feedback).
    case betaFeedback(BetaFeedbackModel, appId: String, accountId: String)
    /// A provisioning profile's detail (Expirations).
    case profile(ProvisioningProfileModel, accountId: String)
    /// A StackConnect project's screen (Project spotlight).
    case project(id: UUID)
    /// A repository's CI runs (Project spotlight, CI/CD health).
    case codeRuns(CodeRepository, accountId: String)
    /// An App Store app's ratings and reviews (Project spotlight).
    case ratingsReviews(appId: String, bundleId: String, appName: String, accountId: String)
    /// The account wizard reconnecting the account (its sign-in again).
    case reconnectAccount(accountId: String)
    /// Nothing to open. Never used by a Now widget element (plan
    /// `now-tab.md` §4.2: every tap navigates; a test walks them).
    case none

    /// The `destination` analytics parameter of `now_widget_tap`: the
    /// `HomeRoute` case it resolves to, a fixed snake_case value.
    var analyticsRoute: String {
        switch self {
        case .app(.appStore, _, _):      return "app_detail"
        case .app(.googlePlay, _, _):    return "google_play_app_detail"
        case .review:                    return "review_detail"
        case .testFlight:                return "test_flight"
        case .analytics:                 return "analytics_dashboard"
        case .remoteConfig:              return "remote_config"
        case .pipelineRun:               return "pipeline_run_detail"
        case .codeRepository:            return "code_repository_detail"
        case .pullRequestComments:       return "pull_request"
        case .delivery:                  return "delivery_tracker"
        case .certificate:               return "certificate_detail"
        case .allActivity:               return "today_activity"
        case .allReviews:                return "all_reviews"
        case .accountsList:              return "accounts_list"
        case .nowWidgetList:             return "now_widget_list"
        case .nowPipelineRuns:           return "now_pipeline_runs"
        case .allApps:                   return "all_apps_and_accounts"
        case .growthMetrics:             return "growth_metrics"
        case .codeRepositories(let ids): return ids.count == 1 ? "code_repository_list" : "accounts_list"
        case .appStoreVersion:           return "version_detail"
        case .submissions:               return "submissions"
        case .googlePlayRelease:         return "google_play_release_detail"
        case .googlePlayTracks:          return "google_play_tracks"
        case .betaFeedback:              return "test_flight_feedback_detail"
        case .profile:                   return "profile_detail"
        case .project:                   return "stack_project"
        case .codeRuns:                  return "code_runs"
        case .ratingsReviews:            return "ratings_reviews"
        case .reconnectAccount:          return "account_reconnect"
        case .none:                      return "none"
        }
    }
}

/// What part of a Now widget was tapped (`now_widget_tap`'s `element`).
enum NowWidgetElement: String, CaseIterable, Sendable {
    /// The widget's title.
    case header
    /// A Live, Needs attention or Activity card.
    case item
    /// A tile of the numbers grid.
    case metric
    /// A New reviews card.
    case review
    /// A row of a Phase D list widget (Release radar, Beta feedback…).
    case row
    /// A summary widget's big number (Realtime, Stability).
    case heroValue = "hero_value"
    /// A row under a summary widget's number (a version of Stability).
    case heroRow = "hero_row"
    /// "See all · N".
    case seeAll = "see_all"

    /// The element a card is.
    init(card: TodayCard) {
        switch card.content {
        case .metric: self = .metric
        case .review where card.section == .reviews: self = .review
        default: self = .item
        }
    }
}
