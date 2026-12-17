import Foundation

// Code host alert pushes (plan `push-subscription.md`, Phase 3): the relay
// turns the webhook deliveries of the repositories turned on in Settings ›
// Push into alert pushes, one category per kind of event. The person picks
// the categories they want (`GET` / `PUT /v1/alert-prefs`).

/// One kind of code host alert, as the relay names it (`sc.kind` of a push,
/// the keys of `/v1/alert-prefs`). Never rename a raw value: it is the
/// relay contract.
enum PushAlertCategory: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case reviewRequested = "review_requested"
    case prReview = "pr_review"
    case prMerged = "pr_merged"
    case prComment = "pr_comment"
    case prCheckFailed = "pr_check_failed"
    case ciFailedDefault = "ci_failed_default"
    case deployment = "deployment"
    case deploymentApproval = "deployment_approval"
    case release = "release"
    case securityAlert = "security_alert"
    /// Someone starred a repository turned on (GitHub only: GitLab and
    /// Azure DevOps have no star webhook). Off by default: a popular
    /// repository can send many, and every delivery is a relay request.
    case star = "star"
    // App Store Connect (Phase 4): fed by the apps' webhooks.
    case appVersionStatus = "app_version_status"
    case buildProcessing = "build_processing"
    case testFlightReview = "testflight_review"
    case testFlightFeedback = "testflight_feedback"
    /// App Store Server Notifications of the apps with "Revenue alerts" on
    /// (`/v1/revenue-hooks`): purchases, new subscriptions, refunds,
    /// cancellations, billing problems. On by default.
    case revenue = "revenue"
    /// Subscription renewals of the same apps. Off by default: there can
    /// be many.
    case revenueRenewals = "revenue_renewals"
    /// The relay's silent pushes (`sc.kind == "sync"`): the app runs its
    /// background refresh when iOS lets it (`SilentPushSyncHandler`).
    case backgroundSync = "background_sync"

    var id: String { rawValue }

    /// What the relay assumes when the device never set the category.
    var isOnByDefault: Bool {
        self != .revenueRenewals && self != .star
    }

    /// The code host categories (Settings › Push › GitHub).
    static var codeHost: [PushAlertCategory] { allCases.filter { $0.group.isCodeHost } }

    /// The App Store Connect categories (Settings › Push › App Store
    /// Connect).
    static var appStoreConnect: [PushAlertCategory] { allCases.filter { $0.group == .appStoreConnect } }

    var group: PushAlertCategoryGroup {
        switch self {
        case .reviewRequested, .prReview, .prMerged, .prComment: return .pullRequests
        case .prCheckFailed, .ciFailedDefault:                    return .ci
        case .deployment, .deploymentApproval:                    return .deployments
        case .release, .securityAlert:                            return .releasesAndSecurity
        case .star:                                               return .community
        case .appVersionStatus, .buildProcessing, .testFlightReview, .testFlightFeedback,
             .revenue, .revenueRenewals:
            return .appStoreConnect
        case .backgroundSync:
            return .background
        }
    }

    var title: String {
        switch self {
        case .reviewRequested:
            return String(localized: "Review requested", comment: "Settings › Push › Notifications: toggle for pushes when someone asks the user to review a pull request. Also the push title.")
        case .prReview:
            return String(localized: "Reviews on your pull requests", comment: "Settings › Push › Notifications: toggle for pushes when the user's pull request is approved or gets changes requested.")
        case .prMerged:
            return String(localized: "Your pull request merged", comment: "Settings › Push › Notifications: toggle for pushes when someone else merges the user's pull request.")
        case .prComment:
            return String(localized: "Comments on your pull requests", comment: "Settings › Push › Notifications: toggle for pushes when someone comments on the user's pull request.")
        case .prCheckFailed:
            return String(localized: "Checks failing on your pull requests", comment: "Settings › Push › Notifications: toggle for pushes when a CI run of the user's pull request fails.")
        case .ciFailedDefault:
            return String(localized: "CI failing on the default branch", comment: "Settings › Push › Notifications: toggle for pushes when CI fails on the repository's default branch.")
        case .deployment:
            return String(localized: "Deployment finished", comment: "Settings › Push › Notifications: toggle for pushes when a deployment succeeds or fails.")
        case .deploymentApproval:
            return String(localized: "Deploy waiting for approval", comment: "Settings › Push › Notifications: toggle for pushes when a deployment waits for a reviewer. Also the push title.")
        case .release:
            return String(localized: "Release published", comment: "Settings › Push › Notifications: toggle for pushes when a release is published.")
        case .securityAlert:
            return String(localized: "Security alerts", comment: "Settings › Push › Notifications: toggle for pushes on Dependabot, code scanning and secret scanning alerts.")
        case .star:
            return String(localized: "New stars", comment: "Settings › Push › Notifications: toggle for pushes when someone stars one of the user's GitHub repositories.")
        case .appVersionStatus:
            return String(localized: "App version status", comment: "Settings › Push › App Store Connect: toggle for pushes when an app version changes status (Waiting for Review, In Review, Ready for Distribution).")
        case .buildProcessing:
            return String(localized: "Build processing", comment: "Settings › Push › App Store Connect: toggle for pushes when an uploaded build finishes or fails processing.")
        case .testFlightReview:
            return String(localized: "TestFlight review", comment: "Settings › Push › App Store Connect: toggle for pushes when the TestFlight beta review of a build changes.")
        case .testFlightFeedback:
            return String(localized: "TestFlight feedback", comment: "Settings › Push › App Store Connect: toggle for pushes when a tester sends feedback or a crash report.")
        case .revenue:
            return String(localized: "Revenue", comment: "Settings › Push › App Store Connect: toggle for pushes on purchases, new subscriptions, refunds, cancellations and billing problems (App Store Server Notifications).")
        case .revenueRenewals:
            return String(localized: "Subscription renewals", comment: "Settings › Push › App Store Connect: toggle for pushes on every auto-renewable subscription renewal.")
        case .backgroundSync:
            return String(localized: "Background checks", comment: "Settings › Push: toggle that lets the push service wake the app now and then to check for changes in the background.")
        }
    }

    var subtitle: String {
        switch self {
        case .reviewRequested:
            return String(localized: "Someone asks you to review a pull request.", comment: "Settings › Push › Notifications: description of the 'Review requested' toggle.")
        case .prReview:
            return String(localized: "Your pull request is approved or needs changes.", comment: "Settings › Push › Notifications: description of the 'Reviews on your pull requests' toggle.")
        case .prMerged:
            return String(localized: "Someone else merges your pull request.", comment: "Settings › Push › Notifications: description of the 'Your pull request merged' toggle.")
        case .prComment:
            return String(localized: "Someone comments on your pull request.", comment: "Settings › Push › Notifications: description of the 'Comments on your pull requests' toggle.")
        case .prCheckFailed:
            return String(localized: "A CI run of your pull request fails.", comment: "Settings › Push › Notifications: description of the 'Checks failing on your pull requests' toggle.")
        case .ciFailedDefault:
            return String(localized: "A CI run on the default branch fails, whoever started it.", comment: "Settings › Push › Notifications: description of the 'CI failing on the default branch' toggle.")
        case .deployment:
            return String(localized: "A deployment succeeds or fails.", comment: "Settings › Push › Notifications: description of the 'Deployment finished' toggle.")
        case .deploymentApproval:
            return String(localized: "A deployment needs a reviewer. Approve or reject it from the notification.", comment: "Settings › Push › Notifications: description of the 'Deploy waiting for approval' toggle.")
        case .release:
            return String(localized: "A new release is published.", comment: "Settings › Push › Notifications: description of the 'Release published' toggle.")
        case .securityAlert:
            return String(localized: "Dependabot, code scanning or secret scanning finds something.", comment: "Settings › Push › Notifications: description of the 'Security alerts' toggle. Dependabot is a GitHub name: keep it as is.")
        case .star:
            return String(localized: "When someone stars a repository you turned on. Several stars in a short time come as one notification.", comment: "Settings › Push › Notifications: description of the 'New stars' toggle.")
        case .appVersionStatus:
            return String(localized: "A version moves through App Review, gets approved, rejected or goes live. Also follows the review live on the Lock Screen.", comment: "Settings › Push › App Store Connect: description of the 'App version status' toggle.")
        case .buildProcessing:
            return String(localized: "An uploaded build is ready, or failed processing.", comment: "Settings › Push › App Store Connect: description of the 'Build processing' toggle.")
        case .testFlightReview:
            return String(localized: "A build is approved or rejected for external testing.", comment: "Settings › Push › App Store Connect: description of the 'TestFlight review' toggle.")
        case .testFlightFeedback:
            return String(localized: "A tester sends screenshot feedback or a crash report.", comment: "Settings › Push › App Store Connect: description of the 'TestFlight feedback' toggle.")
        case .revenue:
            return String(localized: "Purchases, new subscriptions, refunds, cancellations and billing problems of the apps with Revenue alerts on.", comment: "Settings › Push › App Store Connect: description of the 'Revenue' toggle. 'Revenue alerts' is the per-app toggle's name.")
        case .revenueRenewals:
            return String(localized: "Every subscription renewal. Off by default: there can be many.", comment: "Settings › Push › App Store Connect: description of the 'Subscription renewals' toggle.")
        case .backgroundSync:
            return String(localized: "Checks your other sources more often.", comment: "Settings › Push: description of the 'Background checks' toggle.")
        }
    }
}

/// How Settings › Push groups the categories.
enum PushAlertCategoryGroup: String, CaseIterable, Sendable, Identifiable {
    case pullRequests
    case ci
    case deployments
    case releasesAndSecurity
    /// Stars (GitHub only).
    case community
    /// App Store Connect's categories (their own screen).
    case appStoreConnect
    /// The silent background checks (Settings › Push).
    case background

    var id: String { rawValue }

    /// The groups of Settings › Push › GitHub.
    static var codeHost: [PushAlertCategoryGroup] { allCases.filter(\.isCodeHost) }

    var isCodeHost: Bool {
        switch self {
        case .pullRequests, .ci, .deployments, .releasesAndSecurity, .community: return true
        case .appStoreConnect, .background:                                     return false
        }
    }

    var title: String {
        switch self {
        case .pullRequests:
            return String(localized: "Pull requests", comment: "Settings › Push › Notifications: group of the pull request alert toggles.")
        case .ci:
            return String(localized: "CI", comment: "Settings › Push › Notifications: group of the CI failure alert toggles.")
        case .deployments:
            return String(localized: "Deployments", comment: "Settings › Push › Notifications: group of the deployment alert toggles.")
        case .releasesAndSecurity:
            return String(localized: "Releases & security", comment: "Settings › Push › Notifications: group of the release and security alert toggles.")
        case .community:
            return String(localized: "Community", comment: "Settings › Push › Notifications: group of the community alert toggles (new stars on a repository).")
        case .appStoreConnect:
            return String(localized: "App Store Connect")
        case .background:
            return String(localized: "Background checks", comment: "Settings › Push: toggle that lets the push service wake the app now and then to check for changes in the background.")
        }
    }

    var categories: [PushAlertCategory] {
        PushAlertCategory.allCases.filter { $0.group == self }
    }
}

/// Which categories alert this device's owner (`/v1/alert-prefs`). A
/// category the relay doesn't list takes the relay's default
/// (`PushAlertCategory.isOnByDefault`).
struct PushAlertPreferences: Equatable, Sendable {
    var categories: [PushAlertCategory: Bool]

    init(categories: [PushAlertCategory: Bool] = [:]) {
        self.categories = categories
    }

    func isOn(_ category: PushAlertCategory) -> Bool {
        categories[category] ?? category.isOnByDefault
    }

    /// The relay's map; unknown keys (a newer relay) are left out.
    init(wire: [String: Bool]) {
        var categories: [PushAlertCategory: Bool] = [:]
        for (key, value) in wire {
            if let category = PushAlertCategory(rawValue: key) {
                categories[category] = value
            }
        }
        self.categories = categories
    }
}
