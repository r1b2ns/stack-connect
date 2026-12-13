import XCTest
@testable import StackConnect

/// `PushWebhookEvents`: the alert categories on → the GitHub webhook events
/// a repository subscribes to (every delivery is a relay request).
final class PushWebhookEventsTests: XCTestCase {

    private let base = ["workflow_run", "workflow_job"]

    func testEveryCategoryOnIsTheElevenEventsOfTheContract() {
        XCTAssertEqual(PushWebhookEvents.events(for: .all(true)), [
            "workflow_run", "workflow_job", "pull_request", "pull_request_review", "pull_request_review_comment",
            "issue_comment", "deployment_status", "release", "dependabot_alert", "code_scanning_alert", "secret_scanning_alert"
        ])
        XCTAssertEqual(PushWebhookEvents.events(for: .all(true)), PushWebhookEvents.all)
    }

    func testNothingKnownCountsAsEveryCategoryOn() {
        XCTAssertEqual(PushWebhookEvents.events(for: PushAlertPreferences()), PushWebhookEvents.all)
    }

    func testEveryCategoryOffKeepsOnlyTheLiveActivityEvents() {
        XCTAssertEqual(PushWebhookEvents.events(for: .all(false)), base)
    }

    func testEachCategoryAlone() {
        let expected: [PushAlertCategory: [String]] = [
            .reviewRequested: base + ["pull_request"],
            .prMerged: base + ["pull_request"],
            .prReview: base + ["pull_request_review"],
            .prComment: base + ["pull_request_review", "pull_request_review_comment", "issue_comment"],
            .prCheckFailed: base,
            .ciFailedDefault: base,
            .deploymentApproval: base,
            .deployment: base + ["deployment_status"],
            .release: base + ["release"],
            .securityAlert: base + ["dependabot_alert", "code_scanning_alert", "secret_scanning_alert"],
            // App Store Connect's categories add nothing to a GitHub webhook.
            .appVersionStatus: base,
            .buildProcessing: base,
            .testFlightReview: base,
            .testFlightFeedback: base,
            .revenue: base,
            .revenueRenewals: base,
            .backgroundSync: base
        ]
        XCTAssertEqual(Set(expected.keys), Set(PushAlertCategory.allCases), "Every category is covered")
        for category in PushAlertCategory.allCases {
            XCTAssertEqual(PushWebhookEvents.events(for: .all(false, except: [category: true])), expected[category],
                           "\(category.rawValue) alone")
        }
    }

    func testCategoriesSharingAnEventListItOnce() {
        let events = PushWebhookEvents.events(for: .all(false, except: [.reviewRequested: true, .prMerged: true,
                                                                        .prReview: true, .prComment: true]))
        XCTAssertEqual(events, base + ["pull_request", "pull_request_review", "pull_request_review_comment", "issue_comment"])
    }

    // MARK: - GitLab

    func testGitLabFlagsPerCategory() {
        let base = PushWebhookEvents.GitLab.base
        XCTAssertEqual(base, ["pipeline_events", "job_events"])
        XCTAssertEqual(PushWebhookEvents.events(for: .all(true), host: .gitlab), PushWebhookEvents.GitLab.all)
        XCTAssertEqual(PushWebhookEvents.events(for: PushAlertPreferences(), host: .gitlab), PushWebhookEvents.GitLab.all,
                       "Nothing known yet: every category counts as on")
        XCTAssertEqual(PushWebhookEvents.events(for: .all(false), host: .gitlab), base)
        let expected: [PushAlertCategory: [String]] = [
            .reviewRequested: base + ["merge_requests_events"],
            .prReview: base + ["merge_requests_events"],
            .prMerged: base + ["merge_requests_events"],
            .prComment: base + ["note_events"],
            .deployment: base + ["deployment_events"],
            .deploymentApproval: base + ["deployment_events"],
            .release: base + ["releases_events", "tag_push_events"],
            .securityAlert: base,
            .prCheckFailed: base,
            .ciFailedDefault: base
        ]
        for (category, events) in expected {
            XCTAssertEqual(PushWebhookEvents.events(for: .all(false, except: [category: true]), host: .gitlab), events,
                           "\(category.rawValue) alone")
        }
        XCTAssertFalse(PushWebhookEvents.containsSecurity(PushWebhookEvents.GitLab.all), "No GitLab list is retried without security")
    }

    func testHostListsDiffer() {
        XCTAssertEqual(PushWebhookEvents.events(for: .all(true), host: .github), PushWebhookEvents.all)
        XCTAssertEqual(PushWebhookEvents.events(for: .all(true), host: .azureDevOps), PushWebhookEvents.AzureDevOps.all)
    }

    // MARK: - Azure DevOps

    func testAzureDevOpsSubscribesToElevenEventTypesWithEveryCategoryOn() {
        XCTAssertEqual(PushWebhookEvents.events(for: .all(true), host: .azureDevOps), [
            "ms.vss-pipelines.run-state-changed-event",
            "ms.vss-pipelines.stage-state-changed-event",
            "ms.vss-pipelines.job-state-changed-event",
            "build.complete",
            "ms.vss-pipelinechecks-events.approval-pending",
            "ms.vss-pipelinechecks-events.approval-completed",
            "git.pullrequest.created",
            "git.pullrequest.updated",
            "git.pullrequest.merged",
            "ms.vss-code.git-pullrequest-comment-event",
            "git.push"
        ])
    }

    func testAzureDevOpsKeepsThePipelineAndApprovalEventsWithEveryCategoryOff() {
        XCTAssertEqual(PushWebhookEvents.events(for: .all(false), host: .azureDevOps), PushWebhookEvents.AzureDevOps.base)
        XCTAssertEqual(PushWebhookEvents.AzureDevOps.base.count, 6)
    }

    func testAzureDevOpsEventTypesPerCategory() {
        let base = PushWebhookEvents.AzureDevOps.base
        let expected: [PushAlertCategory: [String]] = [
            .reviewRequested: base + ["git.pullrequest.created", "git.pullrequest.updated"],
            .prReview: base + ["git.pullrequest.updated"],
            .prMerged: base + ["git.pullrequest.updated", "git.pullrequest.merged"],
            .prComment: base + ["ms.vss-code.git-pullrequest-comment-event"],
            .release: base + ["git.push"],
            .deploymentApproval: base,
            .deployment: base,
            .securityAlert: base
        ]
        for (category, events) in expected {
            XCTAssertEqual(PushWebhookEvents.events(for: .all(false, except: [category: true]), host: .azureDevOps), events,
                           "\(category.rawValue) alone")
        }
    }

    func testEveryAzureDevOpsEventTypeHasAPublisher() {
        XCTAssertEqual(AzureServiceHookEvent.catalog.map(\.eventType), PushWebhookEvents.AzureDevOps.all)
    }

    func testWithoutSecurity() {
        XCTAssertEqual(PushWebhookEvents.withoutSecurity(PushWebhookEvents.all), [
            "workflow_run", "workflow_job", "pull_request", "pull_request_review", "pull_request_review_comment",
            "issue_comment", "deployment_status", "release"
        ])
        XCTAssertTrue(PushWebhookEvents.containsSecurity(PushWebhookEvents.all))
        XCTAssertFalse(PushWebhookEvents.containsSecurity(base))
    }

    func testUpToDateIsTheComputedListOrItWithoutSecurityInAnyOrder() {
        let wanted = PushWebhookEvents.events(for: .all(false, except: [.release: true, .securityAlert: true]))

        XCTAssertTrue(PushWebhookEvents.isUpToDate(wanted.reversed(), wanted: wanted))
        XCTAssertTrue(PushWebhookEvents.isUpToDate(base + ["release"], wanted: wanted))
        XCTAssertFalse(PushWebhookEvents.isUpToDate(PushWebhookEvents.all, wanted: wanted), "Extra events cost relay requests")
        XCTAssertFalse(PushWebhookEvents.isUpToDate(base, wanted: wanted))
    }
}
