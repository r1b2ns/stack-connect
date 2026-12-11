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

    var id: String { rawValue }

    var group: PushAlertCategoryGroup {
        switch self {
        case .reviewRequested, .prReview, .prMerged, .prComment: return .pullRequests
        case .prCheckFailed, .ciFailedDefault:                    return .ci
        case .deployment, .deploymentApproval:                    return .deployments
        case .release, .securityAlert:                            return .releasesAndSecurity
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
        }
    }
}

/// How Settings › Push groups the categories.
enum PushAlertCategoryGroup: String, CaseIterable, Sendable, Identifiable {
    case pullRequests
    case ci
    case deployments
    case releasesAndSecurity

    var id: String { rawValue }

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
        }
    }

    var categories: [PushAlertCategory] {
        PushAlertCategory.allCases.filter { $0.group == self }
    }
}

/// Which categories alert this device's owner (`/v1/alert-prefs`). A
/// category the relay doesn't list counts as on (the relay's default).
struct PushAlertPreferences: Equatable, Sendable {
    var categories: [PushAlertCategory: Bool]

    init(categories: [PushAlertCategory: Bool] = [:]) {
        self.categories = categories
    }

    func isOn(_ category: PushAlertCategory) -> Bool {
        categories[category] ?? true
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
