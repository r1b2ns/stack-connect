import XCTest
@testable import StackConnect

/// The per-launch budget rules of the launch notices (plan §4.1).
final class LaunchNoticeLevelTests: XCTestCase {

    func testOrderIsTheLevelValue() {
        XCTAssertEqual(LaunchNoticeLevel.allCases.sorted(), [.blocking, .required, .onboarding, .whatsNew, .announcement, .reviewRequest, .support])
    }

    func testEveryManagedLevelIsAllowedInAFreshLaunch() {
        for level in LaunchNoticeLevel.allCases where level != .blocking {
            XCTAssertTrue(level.isAllowed(afterShown: []), "\(level)")
        }
    }

    func testBlockingIsNeverManaged() {
        XCTAssertFalse(LaunchNoticeLevel.blocking.isAllowed(afterShown: []))
    }

    func testOnboardingExcludesLevelsThreeToSix() {
        for level: LaunchNoticeLevel in [.whatsNew, .announcement, .reviewRequest, .support] {
            XCTAssertFalse(level.isAllowed(afterShown: [.onboarding]), "\(level)")
        }
        XCTAssertTrue(LaunchNoticeLevel.required.isAllowed(afterShown: [.onboarding]))
    }

    func testWhatsNewExcludesLevelsFourToSix() {
        for level: LaunchNoticeLevel in [.announcement, .reviewRequest, .support] {
            XCTAssertFalse(level.isAllowed(afterShown: [.whatsNew]), "\(level)")
        }
        XCTAssertTrue(LaunchNoticeLevel.required.isAllowed(afterShown: [.whatsNew]))
    }

    func testAnnouncementExcludesLevelsFiveAndSix() {
        XCTAssertFalse(LaunchNoticeLevel.reviewRequest.isAllowed(afterShown: [.announcement]))
        XCTAssertFalse(LaunchNoticeLevel.support.isAllowed(afterShown: [.announcement]))
        XCTAssertTrue(LaunchNoticeLevel.required.isAllowed(afterShown: [.announcement]))
    }

    func testOnePromoPerLaunch() {
        XCTAssertFalse(LaunchNoticeLevel.support.isAllowed(afterShown: [.reviewRequest]))
        XCTAssertFalse(LaunchNoticeLevel.reviewRequest.isAllowed(afterShown: [.support]))
        XCTAssertFalse(LaunchNoticeLevel.support.isAllowed(afterShown: [.support]))
    }

    func testRequiredFollowsAnything() {
        XCTAssertTrue(LaunchNoticeLevel.required.isAllowed(afterShown: [.onboarding, .whatsNew, .announcement, .support, .required]))
    }

    func testOnboardingComesBackAfterAnything() {
        // "Delete All Accounts" brings the onboarding back in the same launch.
        XCTAssertTrue(LaunchNoticeLevel.onboarding.isAllowed(afterShown: [.whatsNew, .announcement, .support, .onboarding]))
    }

    func testRequiredDoesNotExcludeOthers() {
        XCTAssertTrue(LaunchNoticeLevel.announcement.isAllowed(afterShown: [.required]))
        XCTAssertTrue(LaunchNoticeLevel.support.isAllowed(afterShown: [.required]))
    }

    func testPromotionalLevels() {
        XCTAssertEqual(LaunchNoticeLevel.allCases.filter(\.isPromotional), [.announcement, .reviewRequest, .support])
    }

    func testTriggers() {
        XCTAssertTrue(LaunchNoticeTrigger.anyTime.isArmed(isColdStartWindowOpen: false, isSyncArmed: false))
        XCTAssertTrue(LaunchNoticeTrigger.coldStart.isArmed(isColdStartWindowOpen: true, isSyncArmed: false))
        XCTAssertFalse(LaunchNoticeTrigger.coldStart.isArmed(isColdStartWindowOpen: false, isSyncArmed: true))
        XCTAssertTrue(LaunchNoticeTrigger.successfulSync.isArmed(isColdStartWindowOpen: false, isSyncArmed: true))
        XCTAssertFalse(LaunchNoticeTrigger.successfulSync.isArmed(isColdStartWindowOpen: true, isSyncArmed: false))
    }
}
