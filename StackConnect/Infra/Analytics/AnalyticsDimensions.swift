import Foundation
import StackProtocols

// Small, closed sets of values sent as analytics parameters. Each raw value is
// a stable snake_case string that dashboards and GA4 custom dimensions are
// built on: never rename one, and map new cases onto existing ones first.
// None of them can carry user data (names, ids, text, URLs).

// MARK: - Errors

/// How an error was shown (`presentation` of `error_shown`).
enum AnalyticsErrorPresentation: String, CaseIterable, Sendable {
    /// `StackErrorContentView`: nothing else on screen.
    case fullScreen = "full_screen"
    /// `StackInlineErrorSection`: above content that stays on screen.
    case inline = "inline"
}

// MARK: - Buckets

/// Coarse duration buckets (`duration_bucket`).
enum AnalyticsDurationBucket: String, CaseIterable, Sendable {
    case under5s = "under_5s"
    case from5To15s = "5_15s"
    case from15To30s = "15_30s"
    case from30To60s = "30_60s"
    case over60s = "over_60s"

    init(duration: Duration) {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        self.init(seconds: seconds)
    }

    init(seconds: Double) {
        switch seconds {
        case ..<5:  self = .under5s
        case ..<15: self = .from5To15s
        case ..<30: self = .from15To30s
        case ..<60: self = .from30To60s
        default:    self = .over60s
        }
    }
}

/// Coarse count buckets (`result_count_bucket`): enough to tell "nothing
/// found" from "a few" and "many", never an exact count of a user's data.
enum AnalyticsCountBucket: String, CaseIterable, Sendable {
    case zero = "0"
    case one = "1"
    case twoToFive = "2_5"
    case sixToTwenty = "6_20"
    case overTwenty = "21_plus"

    init(count: Int) {
        switch count {
        case ..<1:     self = .zero
        case 1:        self = .one
        case 2...5:    self = .twoToFive
        case 6...20:   self = .sixToTwenty
        default:       self = .overTwenty
        }
    }
}

/// Small counts as `"0"`, `"1"`, `"2"` or `"3+"`: the `account_count` user
/// property and the `attempts` of the account wizard's Cancel tap. A handful
/// of GA4 values, enough to tell "never" from "once" from "kept trying".
enum AnalyticsSmallCountBucket {
    static func value(for count: Int) -> String {
        count >= 3 ? "3+" : String(max(count, 0))
    }
}

/// How long the app was away, or the time until a relaunch (`away_bucket`
/// of `onboarding_resumed`, `since_bucket` of `onboarding_abandoned`).
enum AnalyticsAwayBucket: String, CaseIterable, Sendable {
    case under1m = "under_1m"
    case from1To10m = "1_10m"
    case from10To60m = "10_60m"
    case over1h = "over_1h"

    init(seconds: TimeInterval) {
        switch seconds {
        case ..<60:   self = .under1m
        case ..<600:  self = .from1To10m
        case ..<3600: self = .from10To60m
        default:      self = .over1h
        }
    }
}

// MARK: - Step timing

/// How a step of a flow was left (`exit` of `onboarding_step_exit`).
enum AnalyticsStepExit: String, CaseIterable, Sendable {
    /// The primary (or secondary) button moved forward.
    case next = "next"
    case back = "back"
    /// Skip, Not now, or Close: the step was passed over.
    case skip = "skip"
    /// A horizontal swipe between the welcome pages.
    case swipe = "swipe"
    /// The account wizard opened over the step (it is entered again when
    /// the wizard closes).
    case wizard = "wizard"
    /// The flow ended on this step.
    case completed = "completed"
}

/// Durations sent as whole seconds (`step_duration_s`, `total_duration_s`).
enum AnalyticsStepTiming {
    /// Longer stays are sent as this: an hour already means "left it open".
    static let maxSeconds = 3600

    /// `interval` in whole seconds, `0...maxSeconds`.
    static func seconds(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        return min(Int(interval), maxSeconds)
    }

    /// `step_duration_s` and `duration_bucket` of a step left after `interval`.
    static func stepDurationParameters(_ interval: TimeInterval) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.stepDurationSeconds: .int(seconds(interval)),
            AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket(seconds: max(interval, 0)).rawValue)
        ]
    }
}

/// Times the steps of a flow for `onboarding_step_exit`: the visit order of
/// the step shown and when it was entered.
struct AnalyticsStepTimer: Equatable, Sendable {
    /// 1 for the first step entered; every entry counts (Back included).
    private(set) var stepIndex = 0
    private(set) var enteredAt: Date?

    mutating func enter(at date: Date) {
        stepIndex += 1
        enteredAt = date
    }

    /// Seconds on the current step at `date` (`0` before the first entry).
    func duration(at date: Date) -> TimeInterval {
        enteredAt.map { max(date.timeIntervalSince($0), 0) } ?? 0
    }

    /// `onboarding_step_exit` for the current step, left at `date`; `nil`
    /// before any step was entered. `parameters` are the step's own
    /// (`page`, `category`, `kind`, `source`).
    func exitEvent(step: AnalyticsScreen, exit: AnalyticsStepExit, at date: Date,
                   parameters: [String: AnalyticsValue] = [:]) -> AnalyticsEvent? {
        guard enteredAt != nil else { return nil }
        var merged = parameters
        merged.merge(AnalyticsStepTiming.stepDurationParameters(duration(at: date))) { _, new in new }
        merged[AnalyticsParameterKey.step] = .string(step.rawValue)
        merged[AnalyticsParameterKey.stepIndex] = .int(stepIndex)
        merged[AnalyticsParameterKey.exit] = .string(exit.rawValue)
        return .action(.onboardingStepExit, on: step, parameters: merged)
    }
}

// MARK: - Sync

/// What started a `SyncService` run (`trigger` of the `sync` action).
enum SyncTrigger: String, CaseIterable, Sendable {
    /// Automatic, while the app is in front (Home appearing).
    case foreground = "foreground"
    /// The background refresh task (`BGAppRefreshTask`).
    case background = "background"
    /// The relay's silent push (`sc.kind == "sync"`, "Background checks"
    /// in Settings › Push): the same work as `background`.
    case silentPush = "silent_push"
    /// The user asked for it (pull to refresh).
    case manual = "manual"
}

// MARK: - Deep links

/// Where an app open came from (`source` of `app_opened_from`).
enum DeepLinkSource: String, CaseIterable, Sendable {
    case notification = "notification"
    case widget = "widget"
    /// A widget tapped while the app had no account ("Open StackConnect to
    /// connect your account"). Opens the Home like `widget`, whose empty
    /// state connects one; a distinct value so that tap can be measured.
    case widgetConnectAccount = "widget_connect_account"
    /// Any other `stackconnect://` URL (an App Store link, Safari, another app).
    case url = "url"
    /// An App Shortcut / App Intent (Siri, Spotlight, the Shortcuts app).
    case shortcut = "shortcut"
    /// An app indexed in Spotlight (`AppSpotlightIndexer`).
    case spotlight = "spotlight"

    /// Query item the widget adds to every URL it opens, so the app can tell a
    /// widget tap from any other URL. Ignored by `DeepLink(url:)`. Its value
    /// is `widget`, or `widget_connect_account` for the no-account widget
    /// (`WidgetLinkSource` in the extension).
    static let queryItemName = "source"
    static let widgetQueryValue = DeepLinkSource.widget.rawValue
    static let widgetConnectAccountQueryValue = DeepLinkSource.widgetConnectAccount.rawValue

    /// The source of a URL that reached `onOpenURL`: the widget marks its
    /// URLs (`widget`, or `widget_connect_account` without an account),
    /// anything else is a plain URL.
    init(openedURL url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = items.first { $0.name == Self.queryItemName }?.value
        switch value {
        case Self.widgetQueryValue:               self = .widget
        case Self.widgetConnectAccountQueryValue: self = .widgetConnectAccount
        default:                                  self = .url
        }
    }
}

/// The route kind a deep link opened (`destination` of `app_opened_from`).
enum AnalyticsDeepLinkDestination: String, CaseIterable, Sendable {
    case home = "home"
    case reviews = "reviews"
    case networkAudit = "network_audit"
    case testFlight = "testflight"
    case remoteConfig = "remote_config"
    case certificates = "certificates"
    case app = "app"
    case review = "review"
    case reimport = "reimport"
    /// A Firebase project's Analytics dashboard (Firebase Analytics widgets).
    case analyticsDashboard = "analytics_dashboard"
    /// Today.
    case today = "today"
    /// A delivery's tracker: the delivery notification.
    case delivery = "delivery"
    /// A CI run's detail.
    case pipelineRun = "pipeline_run"
    /// A pull request's detail (code host alert pushes).
    case pullRequest = "pull_request"
    /// A repository's home (code host alert pushes).
    case repository = "repository"
    /// An app's Revenue screen (revenue alert pushes).
    case revenue = "revenue"
    /// Settings › Push with the manage subscriptions sheet (the "renewal
    /// failed" billing push).
    case pushSubscriptionManage = "push_subscription_manage"
    /// The StackConnect Push subscription flow (the "subscription ended"
    /// billing push).
    case pushSubscriptionSubscribe = "push_subscription_subscribe"
    /// Not a link the app understands.
    case unknown = "unknown"

    init(url: URL) {
        guard let link = DeepLink(url: url) else {
            self = .unknown
            return
        }
        switch link {
        case .home:         self = .home
        case .reviews:      self = .reviews
        case .networkAudit: self = .networkAudit
        case .testFlight:   self = .testFlight
        case .remoteConfig: self = .remoteConfig
        case .certificates: self = .certificates
        case .app:          self = .app
        case .review:       self = .review
        case .reimport:     self = .reimport
        case .analyticsDashboard: self = .analyticsDashboard
        case .today:        self = .today
        case .delivery:     self = .delivery
        case .pipelineRun:  self = .pipelineRun
        case .pullRequest:  self = .pullRequest
        case .repository:   self = .repository
        case .revenue:      self = .revenue
        case .pushSubscriptionManage:    self = .pushSubscriptionManage
        case .pushSubscriptionSubscribe: self = .pushSubscriptionSubscribe
        }
    }
}

// MARK: - Google Play

/// A Google Play track by kind (`track`). Custom track names are chosen by
/// the developer, so they all collapse into `custom`.
enum AnalyticsTrackKind: String, CaseIterable, Sendable {
    case production = "production"
    case openTesting = "open_testing"
    case closedTesting = "closed_testing"
    case internalTesting = "internal_testing"
    case custom = "custom"

    init(_ kind: GooglePlayTrackKind) {
        switch kind {
        case .production:      self = .production
        case .openTesting:     self = .openTesting
        case .closedTesting:   self = .closedTesting
        case .internalTesting: self = .internalTesting
        case .custom:          self = .custom
        }
    }

    init(track: String) {
        self.init(GooglePlayTrackKind(track: track))
    }
}

/// What a Google Play release write does (`kind` of `release_write`).
enum AnalyticsReleaseWriteKind: String, CaseIterable, Sendable {
    case setRollout = "set_rollout"
    case halt = "halt"
    case resume = "resume"
    case complete = "complete"
    case updateMetadata = "update_metadata"
    case create = "create"
    case promote = "promote"

    init(_ change: GooglePlayReleaseChange) {
        switch change {
        case .setRollout:     self = .setRollout
        case .halt:           self = .halt
        case .resume:         self = .resume
        case .complete:       self = .complete
        case .updateMetadata: self = .updateMetadata
        case .create:         self = .create
        case .promote:        self = .promote
        }
    }
}

// MARK: - Split view navigation

/// Where a root navigation (split view sidebar item or compact tab) came from (`source` of the `navigate` and
/// `find` actions, and of the menu `refresh`). Same key as the deep-link
/// `source` of `app_opened_from`: the action name tells the two value sets
/// apart.
enum AnalyticsNavigationOrigin: String, CaseIterable, Sendable {
    /// A click (or keyboard selection) in the split view sidebar, including
    /// its "+" header buttons and account context menus.
    case sidebar = "sidebar"
    /// A menu-bar command or its keyboard shortcut (⌘⇧N, ⌘F, ⌘R, ⌘1–4, ⌘,).
    case menuCommand = "menu_command"
    /// A release queue KPI tile on the iPad / Mac dashboard.
    case dashboardTile = "dashboard_tile"
    /// The compact-width tab bar (Apps / Authenticator / Settings).
    case tabBar = "tab_bar"
}

/// The kind of split view sidebar item opened (`destination` of `navigate`).
/// Accounts are reduced to the team tool shown: never an account name or id.
/// Same key as the deep-link `destination` of `app_opened_from`.
enum AnalyticsSidebarDestination: String, CaseIterable, Sendable {
    case dashboard = "dashboard"
    case releaseQueueInReview = "release_queue_in_review"
    case releaseQueueAwaitingRelease = "release_queue_awaiting_release"
    case recentReviews = "recent_reviews"
    case accountApps = "account_apps"
    case accountUsers = "account_users"
    case accountDevices = "account_devices"
    case accountCertificates = "account_certificates"
    case accountIdentifiers = "account_identifiers"
    case accountProfiles = "account_profiles"
    case accountManage = "account_manage"
    case addAccount = "add_account"
    /// The Authenticator: sidebar item or compact tab.
    case authenticator = "authenticator"
    /// Projects: the split view sidebar's Projects item.
    case projects = "projects"
    case settings = "settings"

    init(_ item: RootSidebarItem) {
        switch item {
        case .dashboard:                       self = .dashboard
        case .releaseQueue(.inReview):         self = .releaseQueueInReview
        case .releaseQueue(.awaitingRelease):  self = .releaseQueueAwaitingRelease
        case .recentReviews:                   self = .recentReviews
        case .account(_, let section):         self.init(section)
        case .addAccount:                      self = .addAccount
        case .authenticator:                   self = .authenticator
        case .projects:                        self = .projects
        case .settings:                        self = .settings
        }
    }

    private init(_ section: RootAccountSection) {
        switch section {
        case .apps:         self = .accountApps
        case .users:        self = .accountUsers
        case .devices:      self = .accountDevices
        case .certificates: self = .accountCertificates
        case .identifiers:  self = .accountIdentifiers
        case .profiles:     self = .accountProfiles
        case .manage:       self = .accountManage
        }
    }
}

/// The root layout picked by `AppRootView` (`ui_layout` user property).
enum AnalyticsUILayout: String, CaseIterable, Sendable {
    /// Compact width: the iPhone Home stack (iPhone, Slide Over, narrow windows).
    case compact = "compact"
    /// Regular width: the split view (iPad full screen, wide windows, Mac).
    case regular = "regular"
}

// MARK: - Reviews inbox

/// The Reviews inbox filter (`kind` of `filter_reviews` on `all_reviews`).
enum AnalyticsReviewsFilter: String, CaseIterable, Sendable {
    case all = "all"
    case appStore = "app_store"
    case googlePlay = "google_play"
    case unreplied = "unreplied"

    init(_ filter: AllReviewsFilter) {
        switch filter {
        case .all:        self = .all
        case .appStore:   self = .appStore
        case .googlePlay: self = .googlePlay
        case .unreplied:  self = .unreplied
        }
    }
}

// MARK: - Error category of any error

extension AnalyticsErrorCategory {

    /// `[error_category: …]` for `error` (by type and status code only, see
    /// `init(connectionError:)`), or nothing without an error.
    static func parameters(for error: Error?) -> [String: AnalyticsValue] {
        guard let error else { return [:] }
        return AnalyticsErrorCategory(connectionError: error).parameters
    }

    /// Categories worth a Crashlytics non-fatal: the service misbehaved or the
    /// error is not understood. User errors (validation, credentials, offline…)
    /// are expected and never recorded.
    var isReportableAsNonFatal: Bool {
        self == .server || self == .unknown
    }
}

// MARK: - Account auth method

extension AccountAuthMethod {
    /// The `auth_method` value: stable snake_case, independent of the stored raw value.
    var analyticsValue: String {
        switch self {
        case .keyFile:      return "key_file"
        case .googleSignIn: return "google_sign_in"
        case .appleIdSignIn: return "apple_id_sign_in"
        case .accessToken:  return "access_token"
        }
    }
}

// MARK: - Deployment reviews

/// Where a deployment review was asked from (`source` of
/// `review_deployment`).
enum AnalyticsDeploymentReviewSource: String, CaseIterable, Sendable {
    /// The Approve / Reject action of a "Deploy waiting for approval" push.
    case notification = "notification"
    /// The Approve / Reject button of the CI run Live Activity.
    case liveActivity = "live_activity"
}

// MARK: - Now

// The Now widget values live with their types, so a new widget kind or
// destination can't ship without one (tests pin them as snake_case):
// `NowWidgetKind.analyticsValue` (`kind`, `widget`: every kind of the 15,
// Phase D included), `NowWidgetElement` (`element`),
// `TodayDestination.analyticsRoute` (`destination`) and
// `NowWidgetTotalBucket` (`total`).
