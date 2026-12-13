import Foundation

/// Which GitHub webhook events a repository turned on in Settings › Push
/// subscribes to, from the alert categories the person keeps on. Every
/// delivery is a relay request (counted against the relay's daily quota,
/// even when it raises no alert), so a webhook only carries the events
/// something on the device needs. Pure: no I/O.
enum PushWebhookEvents {

    /// The CI Live Activity's events. Always on: they also carry the
    /// `pr_check_failed`, `ci_failed_default` and `deployment_approval`
    /// alerts.
    static let base = ["workflow_run", "workflow_job"]

    /// The events GitHub may refuse (422) on a repository without the
    /// security features: the webhook is then set without them.
    static let security = ["dependabot_alert", "code_scanning_alert", "secret_scanning_alert"]

    /// Every event the relay handles (plan `push-subscription.md`, "Phase 3
    /// contract"), in the order the lists are sent.
    static let all = base + [
        "pull_request", "pull_request_review", "pull_request_review_comment", "issue_comment",
        "deployment_status", "release"
    ] + security

    /// The events `category` needs on top of `base`.
    static func events(for category: PushAlertCategory) -> [String] {
        switch category {
        case .reviewRequested, .prMerged:
            return ["pull_request"]
        case .prReview:
            return ["pull_request_review"]
        case .prComment:
            return ["pull_request_review", "issue_comment", "pull_request_review_comment"]
        case .deployment:
            return ["deployment_status"]
        case .release:
            return ["release"]
        case .securityAlert:
            return security
        case .prCheckFailed, .ciFailedDefault, .deploymentApproval:
            return []
        case .appVersionStatus, .buildProcessing, .testFlightReview, .testFlightFeedback,
             .revenue, .revenueRenewals:
            // App Store Connect's (`AppStoreWebhookEvents`).
            return []
        case .backgroundSync:
            return []
        }
    }

    /// `base` plus the events of every category on (a category the
    /// preferences don't list counts as on), in `all`'s order.
    static func events(for preferences: PushAlertPreferences) -> [String] {
        var wanted = Set(base)
        for category in PushAlertCategory.allCases where preferences.isOn(category) {
            wanted.formUnion(events(for: category))
        }
        return all.filter { wanted.contains($0) }
    }

    /// `events` without the security ones (what a repository that refused
    /// them keeps).
    static func withoutSecurity(_ events: [String]) -> [String] {
        let security = Set(security)
        return events.filter { !security.contains($0) }
    }

    /// Whether `events` carries any security event.
    static func containsSecurity(_ events: [String]) -> Bool {
        !Set(events).isDisjoint(with: security)
    }

    /// A webhook carrying `wanted`, or `wanted` without the security events,
    /// is up to date: the shorter one is what a repository that refused the
    /// security events keeps (asking again on every launch would only get
    /// the same 422).
    static func isUpToDate(_ current: [String], wanted: [String]) -> Bool {
        let current = Set(current)
        return current == Set(wanted) || current == Set(withoutSecurity(wanted))
    }
}
