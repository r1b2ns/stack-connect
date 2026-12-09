import XCTest
@testable import StackConnect

/// What VoiceOver reads on Today (plan `today.md` phase 6): the delivery
/// stage strip's current stage and progress, a metric tile's value with its
/// caption, a review's rating.
final class TodayAccessibilityTests: XCTestCase {

    private typealias F = TodayFixtures

    private func delivery(state: DeliveryState, statuses: [DeliveryStageStatus]) -> Delivery {
        let repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/ev-white-label", id: "wl")
        let run = CodePipelineRun(id: "r1", name: "Deploy QA", branch: "deploy/qa", commitSHA: nil, state: .running, conclusion: nil,
                                  rawStatus: "x", startedAt: F.now, finishedAt: nil, webURL: nil)
        let stages = zip(DeliveryStageKind.allCases, statuses).map { DeliveryStage(kind: $0, status: $1) }
        return Delivery(id: "d", accountId: "az", repository: repository, run: run, apps: [], link: .strongMatch, targets: [],
                        state: state, stages: stages, endedAt: nil)
    }

    func testTheStageStripReadsTheCurrentStageAndTheProgress() {
        let running = delivery(state: .running, statuses: [.done, .current, .notStarted, .notStarted, .notStarted])
        XCTAssertEqual(TodayDeliveryPresentation.stageProgress(running), "CI, stage 2 of 5")

        let failed = delivery(state: .failed, statuses: [.done, .done, .done, .failed, .notStarted])
        XCTAssertEqual(TodayDeliveryPresentation.stageProgress(failed), "Processing, stage 4 of 5")

        let ready = delivery(state: .ready, statuses: [.done, .done, .done, .skipped, .done])
        XCTAssertEqual(TodayDeliveryPresentation.stageProgress(ready), "Ready, stage 5 of 5")
    }

    func testAMetricTileReadsItsValueThenItsCaption() {
        XCTAssertEqual(TodayMetricPresentation.accessibilityValue(value: "1,284", caption: "Last 7 days"), "1,284, Last 7 days")
        XCTAssertEqual(TodayMetricPresentation.accessibilityValue(value: "12", caption: "9 passed · 2 failed · 1 running\nLast 24 hours"),
                       "12, 9 passed · 2 failed · 1 running, Last 24 hours", "A two-line caption reads as one value")
    }

    func testAReviewsRatingReadsAsStars() {
        XCTAssertEqual(TodayCopy.stars(1), "1 star")
        XCTAssertEqual(TodayCopy.stars(4), "4 stars")
    }
}
