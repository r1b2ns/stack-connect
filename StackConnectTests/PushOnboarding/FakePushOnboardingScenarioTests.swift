import XCTest
@testable import StackConnect

/// The fake data mode's launch arguments for the push pages.
@MainActor
final class FakePushOnboardingScenarioTests: XCTestCase {

    func testDefaults() {
        let scenario = FakePushOnboardingScenario(arguments: ["StackConnect"])
        XCTAssertFalse(scenario.showsPushOnboarding)
        XCTAssertFalse(scenario.showsOnboarding)
        XCTAssertEqual(scenario.profile, .developer)
        XCTAssertEqual(scenario.connected, .both)
        XCTAssertEqual(scenario.startStep, .live)
        XCTAssertTrue(scenario.isTrialEligible)
        XCTAssertFalse(scenario.isSubscribed)
        XCTAssertEqual(scenario.purchase, .success)
        XCTAssertEqual(scenario.redeem, .redeemed)
        XCTAssertEqual(scenario.restore, .none)
        XCTAssertTrue(scenario.allowsNotifications)
        XCTAssertEqual(scenario.delay, .milliseconds(700))
    }

    func testEveryArgument() {
        let scenario = FakePushOnboardingScenario(arguments: [
            "StackConnect",
            "-StackFakePushOnboarding", "YES",
            "-StackFakeShowOnboarding", "true",
            "-StackFakePushProfile", "other",
            "-StackFakePushConnected", "code",
            "-StackFakePushStep", "configure",
            "-StackFakePushTrial", "NO",
            "-StackFakePushSubscribed", "YES",
            "-StackFakePushPurchase", "pending",
            "-StackFakePushRedeem", "failed",
            "-StackFakePushRestore", "restored",
            "-StackFakePushPermission", "deny",
            "-StackFakePushDelay", "0"
        ])
        XCTAssertTrue(scenario.showsPushOnboarding)
        XCTAssertTrue(scenario.showsOnboarding)
        XCTAssertEqual(scenario.profile, .other)
        XCTAssertEqual(scenario.connected, .code)
        XCTAssertEqual(scenario.startStep, .configure)
        XCTAssertFalse(scenario.isTrialEligible)
        XCTAssertTrue(scenario.isSubscribed)
        XCTAssertEqual(scenario.purchase, .pending)
        XCTAssertEqual(scenario.redeem, .failed)
        XCTAssertEqual(scenario.restore, .restored)
        XCTAssertFalse(scenario.allowsNotifications)
        XCTAssertEqual(scenario.context, PushOnboardingContext(profile: .other, connected: .code))
        XCTAssertEqual(scenario.delay, .zero)
    }

    func testUnknownValuesKeepTheDefaultsAndTheLastOccurrenceWins() {
        let scenario = FakePushOnboardingScenario(arguments: [
            "-StackFakePushProfile", "pilot",
            "-StackFakePushStep", "nowhere",
            "-StackFakePushConnected", "stores", "-StackFakePushConnected", "both",
            "-StackFakePushDelay", "-5"
        ])
        XCTAssertEqual(scenario.profile, .developer)
        XCTAssertEqual(scenario.startStep, .live)
        XCTAssertEqual(scenario.connected, .both)
        XCTAssertEqual(scenario.delay, .milliseconds(700))
    }

    func testTheScriptedDependenciesFollowTheScenario() async {
        var scenario = FakePushOnboardingScenario()
        scenario.isSubscribed = true
        scenario.connected = .stores
        scenario.delay = .zero
        let dependencies = scenario.dependencies()

        let entitlement = await dependencies.purchasing.currentEntitlement()
        XCTAssertEqual(entitlement?.source, .offerCode)
        XCTAssertEqual(entitlement?.freeMonths, 3)
        XCTAssertGreaterThan(entitlement?.freeUntil ?? .distantPast, Date(), "Free until a future date")
        let status = await dependencies.permission.authorizationStatus()
        XCTAssertEqual(status, .notDetermined, "Asked on the permission page, before the paywall")
        let allowed = await dependencies.permission.requestAuthorization()
        XCTAssertTrue(allowed)
    }

    /// `-StackFakePushPermission authorized|denied`: the setting before the
    /// pages ask (the permission page is skipped, or shows its banner).
    func testThePermissionArgumentScriptsTheEarlierSetting() async {
        let cases: [(String, PushNotificationAuthorization, Bool)] = [
            ("allow", .notDetermined, true), ("deny", .notDetermined, false),
            ("authorized", .authorized, true), ("denied", .denied, false)
        ]
        for (argument, status, allows) in cases {
            let scenario = FakePushOnboardingScenario(arguments: ["-StackFakePushPermission", argument])
            XCTAssertEqual(scenario.notificationStatus, status, argument)
            XCTAssertEqual(scenario.allowsNotifications, allows, argument)
            let read = await scenario.dependencies().permission.authorizationStatus()
            XCTAssertEqual(read, status, argument)
        }
    }
}
