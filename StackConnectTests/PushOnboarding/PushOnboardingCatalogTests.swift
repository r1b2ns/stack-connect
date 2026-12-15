import XCTest
@testable import StackConnect

/// The first page's example per profile (prototype `profileData()` and
/// `otherProfile()`) and its loop (`live()`).
final class PushOnboardingCatalogTests: XCTestCase {

    private func intro(_ profile: OnboardingProfile, _ connected: PushConnectedAccounts = .stores) -> PushIntroExample {
        PushOnboardingCatalog.intro(for: PushOnboardingContext(profile: profile, connected: connected))
    }

    // MARK: Profile → example

    func testEachProfileGetsItsExample() {
        let developer = intro(.developer)
        XCTAssertEqual(developer.live, .ci)
        XCTAssertEqual(developer.rich, .approved)
        XCTAssertEqual(developer.notification, PushOnboardingCatalog.Notifications.approved)

        let support = intro(.support)
        XCTAssertNil(support.live)
        XCTAssertEqual(support.rich, .review)
        XCTAssertEqual(support.notification, PushOnboardingCatalog.Notifications.lowReview)

        let marketing = intro(.marketing)
        XCTAssertNil(marketing.live)
        XCTAssertEqual(marketing.rich, .subscription)
        XCTAssertEqual(marketing.notification, PushOnboardingCatalog.Notifications.subscription)

        for profile in [OnboardingProfile.manager, .admin] {
            let example = intro(profile)
            XCTAssertEqual(example.live, .review, "\(profile)")
            XCTAssertEqual(example.rich, .approved, "\(profile)")
            XCTAssertEqual(example.notification, PushOnboardingCatalog.Notifications.approved, "\(profile)")
        }
    }

    func testTheExampleIgnoresTheAccountsExceptForOther() {
        for profile in OnboardingProfile.allCases where profile != .other {
            XCTAssertEqual(intro(profile, .stores), intro(profile, .code), "\(profile)")
            XCTAssertEqual(intro(profile, .code), intro(profile, .both), "\(profile)")
        }
    }

    func testOtherFollowsTheAccountsConnected() {
        let stores = intro(.other, .stores)
        XCTAssertNil(stores.live)
        XCTAssertEqual(stores.rich, .review)
        XCTAssertEqual(stores.notification, PushOnboardingCatalog.Notifications.lowReview)

        let code = intro(.other, .code)
        XCTAssertEqual(code.live, .ci)
        XCTAssertEqual(code.rich, .build)
        XCTAssertEqual(code.notification, PushOnboardingCatalog.Notifications.buildFailed)
        XCTAssertEqual(code.title, intro(.developer).title, "Same title as the Developer's")
        XCTAssertNotEqual(code.body, intro(.developer).body)

        let both = intro(.other, .both)
        XCTAssertNil(both.live)
        XCTAssertEqual(both.rich, .approved)
        XCTAssertEqual(both.notification, PushOnboardingCatalog.Notifications.approved)
        XCTAssertEqual(both.foot, stores.foot)
    }

    func testEveryExampleDescribesItselfToVoiceOver() {
        for profile in OnboardingProfile.allCases {
            for connected in PushConnectedAccounts.allCases {
                let example = intro(profile, connected)
                XCTAssertFalse(example.accessibilityLabel.isEmpty)
                XCTAssertFalse(example.title.isEmpty)
                XCTAssertFalse(example.foot.isEmpty)
            }
        }
    }

    func testEveryRichExampleHasActions() {
        for example in PushRichExample.allCases {
            let content = PushOnboardingCatalog.rich(example)
            XCTAssertFalse(content.actions.isEmpty, "\(example)")
        }
        XCTAssertTrue(PushOnboardingCatalog.rich(.build).actions.last?.isDestructive == true, "Mute This Workflow is red")
        XCTAssertEqual(PushOnboardingCatalog.rich(.build).log.count, 4)
        XCTAssertNotNil(PushOnboardingCatalog.rich(.review).stars)
        XCTAssertNotNil(PushOnboardingCatalog.rich(.testFlight).screenshotQuote)
        XCTAssertEqual(PushOnboardingCatalog.rich(.subscription).meta.count, 4)
    }

    // MARK: Timeline

    func testTheLoopWithALiveActivity() {
        let timeline = PushIntroTimeline(live: .ci)
        XCTAssertEqual(timeline.cycleLength, 21)
        XCTAssertFalse(timeline.isLiveVisible(at: 0))
        XCTAssertTrue(timeline.isLiveVisible(at: 1))
        XCTAssertFalse(timeline.isNotificationVisible(at: 6))
        XCTAssertTrue(timeline.isNotificationVisible(at: 7))
        XCTAssertFalse(timeline.isRichVisible(at: 8))
        XCTAssertTrue(timeline.isRichVisible(at: 9))
        XCTAssertTrue(timeline.isRichVisible(at: 14))
        XCTAssertFalse(timeline.isRichVisible(at: 15), "Pause before the loop starts again")
        XCTAssertFalse(timeline.isNotificationVisible(at: 15))
        XCTAssertEqual(timeline.next(after: 20), 0)
    }

    func testTheLoopWithoutALiveActivity() {
        let timeline = PushIntroTimeline(live: nil)
        XCTAssertEqual(timeline.cycleLength, 16)
        XCTAssertTrue(timeline.isNotificationVisible(at: 2))
        XCTAssertFalse(timeline.isRichVisible(at: 3))
        XCTAssertTrue(timeline.isRichVisible(at: 4))
        XCTAssertFalse(timeline.isRichVisible(at: 10))
        XCTAssertEqual(timeline.next(after: 15), 0)
        XCTAssertEqual(timeline.next(after: 3), 4)
    }

    func testTheCIRunMovesThroughItsSteps() {
        let start = PushOnboardingCatalog.liveFrame(.ci, tick: 0)
        XCTAssertEqual(start.progress, 0)
        XCTAssertTrue(start.isPulsing)

        let second = PushOnboardingCatalog.liveFrame(.ci, tick: 2)
        XCTAssertEqual(second.progress, 0.3, accuracy: 0.0001)
        XCTAssertTrue(second.isPulsing)

        let done = PushOnboardingCatalog.liveFrame(.ci, tick: 6)
        XCTAssertEqual(done.progress, 1)
        XCTAssertFalse(done.isPulsing)
        XCTAssertEqual(PushOnboardingCatalog.liveFrame(.ci, tick: 12), done, "Stays done until the loop restarts")
        XCTAssertNotEqual(start.status, second.status, "Started, then Running")
        XCTAssertNotEqual(second.status, done.status)
    }

    func testAppReviewMovesFromWaitingToApproved() {
        let waiting = PushOnboardingCatalog.liveFrame(.review, tick: 2)
        let inReview = PushOnboardingCatalog.liveFrame(.review, tick: 3)
        let approved = PushOnboardingCatalog.liveFrame(.review, tick: 6)
        XCTAssertEqual(waiting.progress, 0.2)
        XCTAssertEqual(inReview.progress, 0.6)
        XCTAssertEqual(approved.progress, 1)
        XCTAssertTrue(waiting.isPulsing)
        XCTAssertFalse(approved.isPulsing)
        XCTAssertEqual(approved.elapsed, "")
    }
}

/// Page 2's order per profile (prototype `alertsFor()`) and page 3's facts.
final class PushOnboardingAlertsCatalogTests: XCTestCase {

    func testTheAlertsAreOrderedForEachProfile() {
        XCTAssertEqual(PushOnboardingCatalog.alertOrder(for: .developer), [.buildFailed, .approved, .testFlightBuild, .testFlightFeedback, .lowReview])
        XCTAssertEqual(PushOnboardingCatalog.alertOrder(for: .support), [.lowReview, .fiveStarReview, .testFlightFeedback, .approved])
        XCTAssertEqual(PushOnboardingCatalog.alertOrder(for: .marketing), [.subscription, .fiveStarReview, .refund, .lowReview, .approved])
        XCTAssertEqual(PushOnboardingCatalog.alertOrder(for: .manager), [.approved, .testFlightBuild, .lowReview, .subscription, .buildFailed])
        XCTAssertEqual(PushOnboardingCatalog.alertOrder(for: .admin), [.approved, .refund, .billing, .subscription, .testFlightBuild])
        XCTAssertEqual(PushOnboardingCatalog.alertOrder(for: .other), [.approved, .lowReview, .testFlightBuild, .subscription, .buildFailed])
    }

    func testAlertsCarryTheirKindInOrder() {
        for profile in OnboardingProfile.allCases {
            XCTAssertEqual(PushOnboardingCatalog.alerts(for: profile).map(\.kind), PushOnboardingCatalog.alertOrder(for: profile))
        }
    }

    func testTheNewestAlertSaysNow() {
        XCTAssertEqual(PushOnboardingCatalog.alert(.buildFailed).when, PushOnboardingCopy.now)
        XCTAssertNotEqual(PushOnboardingCatalog.alert(.approved).when, PushOnboardingCopy.now)
        XCTAssertNil(PushOnboardingCatalog.alert(.buildFailed).minutesAgo)
        XCTAssertEqual(PushOnboardingCatalog.alert(.billing).minutesAgo, 300)
    }

    func testThePrivacyPageHasThreeChecksThenRemoval() {
        let facts = PushOnboardingCatalog.privacyFacts
        XCTAssertEqual(facts.map(\.id), ["keys", "events", "account", "remove"])
        XCTAssertEqual(facts.map(\.isCheck), [true, true, true, false])
    }
}
