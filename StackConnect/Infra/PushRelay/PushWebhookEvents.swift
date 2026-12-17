import Foundation

/// Which webhook events (GitHub) or project hook flags (GitLab) a
/// repository turned on in Settings › Push subscribes to, from the alert categories the person keeps on. Every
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
        "deployment_status", "release", "star"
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
        case .star:
            return ["star"]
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

    /// The events of `host`'s webhook for `preferences`: GitHub's event
    /// names, GitLab's project hook flags (`GitLab`), or Azure DevOps'
    /// service hook event types (`AzureDevOps`).
    static func events(for preferences: PushAlertPreferences, host: CodeHostKind) -> [String] {
        switch host {
        case .github:      return events(for: preferences)
        case .gitlab:      return GitLab.events(for: preferences)
        case .azureDevOps: return AzureDevOps.events(for: preferences)
        }
    }

    // MARK: - GitLab

    /// GitLab's project hook flags (plan `push-subscription.md`, "Phase 3
    /// contract: GitLab"), named as the hooks API names them: each one is a
    /// boolean of `POST` / `PUT /projects/:id/hooks`. Push events stay off.
    enum GitLab {

        /// The CI Live Activity's: job events give per-job progress,
        /// pipeline events the run's status (and the `pr_check_failed` /
        /// `ci_failed_default` alerts).
        static let base = ["pipeline_events", "job_events"]

        /// Every flag the app sets, in the order the lists are sent.
        static let all = base + [
            "merge_requests_events", "note_events", "deployment_events", "releases_events", "tag_push_events"
        ]

        /// The flags `category` needs on top of `base`.
        static func events(for category: PushAlertCategory) -> [String] {
            switch category {
            case .reviewRequested, .prReview, .prMerged:
                return ["merge_requests_events"]
            case .prComment:
                return ["note_events"]
            case .deployment, .deploymentApproval:
                // "Deploy waiting for approval" is a `blocked` Deployment
                // Hook on GitLab (a job event on GitHub).
                return ["deployment_events"]
            case .release:
                return ["releases_events", "tag_push_events"]
            case .prCheckFailed, .ciFailedDefault:
                return []
            case .securityAlert:
                // Not sent for GitLab (vulnerability hooks are Ultimate only).
                return []
            case .star:
                // GitLab project hooks have no star event.
                return []
            case .appVersionStatus, .buildProcessing, .testFlightReview, .testFlightFeedback,
                 .revenue, .revenueRenewals, .backgroundSync:
                return []
            }
        }

        /// `base` plus the flags of every category on, in `all`'s order.
        static func events(for preferences: PushAlertPreferences) -> [String] {
            var wanted = Set(base)
            for category in PushAlertCategory.allCases where preferences.isOn(category) {
                wanted.formUnion(events(for: category))
            }
            return all.filter { wanted.contains($0) }
        }
    }

    // MARK: - Azure DevOps

    /// Azure DevOps' service hook event types (plan `push-subscription.md`,
    /// "Phase 3 contract: Azure DevOps"): one service hook subscription per
    /// event type, all delivering to the relay's hook URL.
    enum AzureDevOps {

        /// The CI Live Activity's, and the `pr_check_failed`,
        /// `ci_failed_default` and `deployment_approval` alerts': always on.
        static let base = [
            "ms.vss-pipelines.run-state-changed-event",
            "ms.vss-pipelines.stage-state-changed-event",
            "ms.vss-pipelines.job-state-changed-event",
            "build.complete",
            "ms.vss-pipelinechecks-events.approval-pending",
            "ms.vss-pipelinechecks-events.approval-completed"
        ]

        /// Every event type the app subscribes to, in the order they are
        /// created (11).
        static let all = base + [
            "git.pullrequest.created",
            "git.pullrequest.updated",
            "git.pullrequest.merged",
            "ms.vss-code.git-pullrequest-comment-event",
            "git.push"
        ]

        /// The event types `category` needs on top of `base`.
        static func events(for category: PushAlertCategory) -> [String] {
            switch category {
            case .reviewRequested:
                return ["git.pullrequest.created", "git.pullrequest.updated"]
            case .prReview:
                return ["git.pullrequest.updated"]
            case .prMerged:
                return ["git.pullrequest.updated", "git.pullrequest.merged"]
            case .prComment:
                return ["ms.vss-code.git-pullrequest-comment-event"]
            case .release:
                // New tags.
                return ["git.push"]
            case .prCheckFailed, .ciFailedDefault, .deploymentApproval:
                // Carried by `base`.
                return []
            case .deployment, .securityAlert, .star:
                // Not sent for Azure DevOps (no service hook for stars).
                return []
            case .appVersionStatus, .buildProcessing, .testFlightReview, .testFlightFeedback,
                 .revenue, .revenueRenewals, .backgroundSync:
                return []
            }
        }

        /// `base` plus the event types of every category on, in `all`'s
        /// order.
        static func events(for preferences: PushAlertPreferences) -> [String] {
            var wanted = Set(base)
            for category in PushAlertCategory.allCases where preferences.isOn(category) {
                wanted.formUnion(events(for: category))
            }
            return all.filter { wanted.contains($0) }
        }

        /// The pipeline events (`base`): they can only filter by project, so
        /// they are subscribed once per project, delivering to the relay's
        /// project hook (`AzureProjectServiceHookManaging`).
        static var pipeline: [String] { base }

        /// `events` without the pipeline ones: what a repository's own
        /// subscriptions carry (filtered by repository).
        static func repositoryEvents(_ events: [String]) -> [String] {
            let pipeline = Set(pipeline)
            return events.filter { !pipeline.contains($0) }
        }

        /// Whether `events` carries a pipeline event.
        static func containsPipeline(_ events: [String]) -> Bool {
            !Set(events).isDisjoint(with: pipeline)
        }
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
