import XCTest
@testable import StackConnect

/// The app review Live Activity's steps bar (`AppReviewProgress`, shared
/// with the widget extension): which of Submitted · In Review · Approved ·
/// Live are done, active, failed or pending for each phase and raw App Store
/// state, and the badge, caption, colour and fill that go with them.
final class AppReviewProgressTests: XCTestCase {

    private typealias Phase = AppReviewActivityAttributes.Phase

    private func statuses(_ progress: AppReviewProgress) -> [AppReviewProgress.Status] {
        progress.items.map(\.status)
    }

    // MARK: - Steps

    func test_steps_areSubmittedInReviewApprovedLive_inOrder() {
        let progress = AppReviewProgress(phase: .inReview, rawState: "IN_REVIEW")
        XCTAssertEqual(progress.items.map(\.step), [.submitted, .inReview, .approved, .live])
        XCTAssertEqual(progress.items.map(\.title), ["Submitted", "In Review", "Approved", "Live"])
    }

    func test_waiting_submittedIsActive() {
        let progress = AppReviewProgress(phase: .waiting, rawState: "WAITING_FOR_REVIEW")
        XCTAssertEqual(statuses(progress), [.active, .pending, .pending, .pending])
        XCTAssertEqual(progress.current, .submitted)
        XCTAssertEqual(progress.tone, .attention)
        XCTAssertEqual(progress.badgeTitle, "Waiting for Review")
        XCTAssertEqual(progress.caption, .waitingForReview)
        XCTAssertEqual(progress.fillDuration, 24 * 3600)
    }

    func test_inReview_submittedDone_inReviewActive() {
        let progress = AppReviewProgress(phase: .inReview, rawState: "IN_REVIEW")
        XCTAssertEqual(statuses(progress), [.done, .active, .pending, .pending])
        XCTAssertEqual(progress.current, .inReview)
        XCTAssertEqual(progress.tone, .running)
        XCTAssertEqual(progress.badgeTitle, "In Review")
        XCTAssertEqual(progress.caption, .inReview)
        XCTAssertEqual(progress.fillDuration, 3600)
        XCTAssertEqual(progress.accessibilityLabel, "In Review, step 2 of 4")
    }

    func test_approved_waitingForDeveloperRelease_approvedActiveOrangeWithoutFill() {
        let progress = AppReviewProgress(phase: .approved, rawState: "PENDING_DEVELOPER_RELEASE")
        XCTAssertEqual(statuses(progress), [.done, .done, .active, .pending])
        XCTAssertEqual(progress.current, .approved)
        XCTAssertEqual(progress.tone, .attention)
        XCTAssertEqual(progress.badgeTitle, "Approved")
        XCTAssertEqual(progress.caption, .approvedWaitingForRelease)
        XCTAssertNil(progress.fillDuration)
    }

    func test_approved_releasing_approvedActiveGreenFilling() {
        for raw in ["PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION"] {
            let progress = AppReviewProgress(phase: .approved, rawState: raw)
            XCTAssertEqual(statuses(progress), [.done, .done, .active, .pending], raw)
            XCTAssertEqual(progress.tone, .done, raw)
            XCTAssertEqual(progress.badgeTitle, "Approved", raw)
            XCTAssertEqual(progress.caption, .approvedReleasing, raw)
            XCTAssertEqual(progress.fillDuration, 3600, raw)
        }
    }

    func test_approved_accepted_plainApproved() {
        let progress = AppReviewProgress(phase: .approved, rawState: "ACCEPTED")
        XCTAssertEqual(statuses(progress), [.done, .done, .active, .pending])
        XCTAssertEqual(progress.tone, .done)
        XCTAssertEqual(progress.caption, .approved)
        XCTAssertEqual(progress.accessibilityLabel, "Approved, step 3 of 4")
    }

    func test_rejected_inReviewFailsRed_badgeNamesTheRejection() {
        let cases = [("REJECTED", "Rejected"), ("METADATA_REJECTED", "Metadata Rejected"),
                     ("INVALID_BINARY", "Invalid Binary"), ("SOMETHING_NEW", "Rejected")]
        for (raw, badge) in cases {
            let progress = AppReviewProgress(phase: .rejected, rawState: raw)
            XCTAssertEqual(statuses(progress), [.done, .failed, .pending, .pending], raw)
            XCTAssertEqual(progress.current, .inReview, raw)
            XCTAssertEqual(progress.tone, .failed, raw)
            XCTAssertEqual(progress.badgeTitle, badge, raw)
            XCTAssertNil(progress.caption, raw)
            XCTAssertNil(progress.fillDuration, raw)
        }
    }

    func test_ready_allDoneGreen_liveIsCurrent_badgeSaysLive() {
        for raw in ["READY_FOR_DISTRIBUTION", "READY_FOR_SALE"] {
            let progress = AppReviewProgress(phase: .ready, rawState: raw)
            XCTAssertEqual(statuses(progress), [.done, .done, .done, .done], raw)
            XCTAssertEqual(progress.current, .live, raw)
            XCTAssertEqual(progress.tone, .done, raw)
            XCTAssertEqual(progress.badgeTitle, "Live", raw)
            XCTAssertEqual(progress.badgeTitle, AppReviewProgress.Step.live.title, raw)
            XCTAssertNil(progress.caption, raw)
            XCTAssertNil(progress.fillDuration, raw)
            XCTAssertEqual(progress.accessibilityLabel, "Live, step 4 of 4", raw)
        }
    }

    // MARK: - Active step style

    func test_activeStep_takesTheProgressTone_othersByStatus() {
        let cases: [(Phase, String, StackStageStrip.Tone)] = [
            (.waiting, "WAITING_FOR_REVIEW", .attention),
            (.inReview, "IN_REVIEW", .running),
            (.approved, "PENDING_DEVELOPER_RELEASE", .attention),
            (.approved, "PENDING_APPLE_RELEASE", .done),
            (.approved, "PROCESSING_FOR_DISTRIBUTION", .done)
        ]
        for (phase, raw, tone) in cases {
            let progress = AppReviewProgress(phase: phase, rawState: raw)
            let active = progress.items.first { $0.status == .active }
            XCTAssertEqual(active.map { progress.tone(of: $0.status) }, tone, raw)
        }
        let rejected = AppReviewProgress(phase: .rejected, rawState: "REJECTED")
        XCTAssertEqual(rejected.items.map { rejected.tone(of: $0.status) }, [.done, .failed, .pending, .pending])
        let inReview = AppReviewProgress(phase: .inReview, rawState: "IN_REVIEW")
        XCTAssertEqual(inReview.items.map { inReview.tone(of: $0.status) }, [.done, .running, .pending, .pending])
    }

    func test_fillInterval_startsWithAHeadStart_andEndsAfterFillDuration() throws {
        let since = Date(timeIntervalSinceReferenceDate: 10_000)
        let progress = AppReviewProgress(phase: .inReview, rawState: "IN_REVIEW")
        let interval = try XCTUnwrap(progress.fillInterval(since: since, isStale: false))
        XCTAssertEqual(interval.upperBound, since.addingTimeInterval(3600))
        // At `since` the fill already shows `fillHeadStart` of the bar.
        let total = interval.upperBound.timeIntervalSince(interval.lowerBound)
        let drawnAtStart = since.timeIntervalSince(interval.lowerBound) / total
        XCTAssertEqual(drawnAtStart, AppReviewProgress.fillHeadStart, accuracy: 0.0001)
        XCTAssertGreaterThan(AppReviewProgress.fillHeadStart, 0)
    }

    func test_fillInterval_nilWhenStale_orWithoutFill() {
        let since = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertNil(AppReviewProgress(phase: .inReview, rawState: "IN_REVIEW").fillInterval(since: since, isStale: true))
        XCTAssertNil(AppReviewProgress(phase: .approved, rawState: "PENDING_DEVELOPER_RELEASE").fillInterval(since: since, isStale: false))
        XCTAssertNil(AppReviewProgress(phase: .rejected, rawState: "REJECTED").fillInterval(since: since, isStale: false))
        XCTAssertNil(AppReviewProgress(phase: .ready, rawState: "READY_FOR_SALE").fillInterval(since: since, isStale: false))
    }

    // MARK: - Invariants

    func test_everyPhase_hasExactlyOneCurrentStep_andActiveOnlyWhileNotFinal() {
        for phase in Phase.allCases {
            let progress = AppReviewProgress(phase: phase, rawState: "")
            let active = progress.items.filter { $0.status == .active }
            if phase.isFinal {
                XCTAssertTrue(active.isEmpty, "\(phase)")
                XCTAssertNil(progress.caption, "\(phase)")
            } else {
                XCTAssertEqual(active.map(\.step), [progress.current], "\(phase)")
                XCTAssertNotNil(progress.caption, "\(phase)")
            }
        }
    }

    func test_initFromContentState_matchesPhaseAndRawState() {
        let state = AppReviewActivityAttributes.ContentState(state: "PENDING_DEVELOPER_RELEASE", phase: .approved,
                                                            since: Date(timeIntervalSinceReferenceDate: 0),
                                                            updatedAt: Date(timeIntervalSinceReferenceDate: 0))
        XCTAssertEqual(AppReviewProgress(state: state),
                       AppReviewProgress(phase: .approved, rawState: "PENDING_DEVELOPER_RELEASE"))
    }

    func test_release_mapsRawStates() {
        XCTAssertEqual(AppReviewProgress.release(rawState: "PENDING_DEVELOPER_RELEASE"), .waitingForRelease)
        XCTAssertEqual(AppReviewProgress.release(rawState: "PENDING_APPLE_RELEASE"), .releasing)
        XCTAssertEqual(AppReviewProgress.release(rawState: "PROCESSING_FOR_DISTRIBUTION"), .releasing)
        XCTAssertEqual(AppReviewProgress.release(rawState: "ACCEPTED"), .approved)
    }
}
