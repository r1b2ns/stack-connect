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
        XCTAssertTrue(scenario.failingKinds.isEmpty)
        XCTAssertTrue(scenario.hasProject)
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
            "-StackFakePushApplyFailures", "repo, Revenue",
            "-StackFakePushNoProject", "YES",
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
        XCTAssertEqual(scenario.failingKinds, ["repo", "revenue"])
        XCTAssertFalse(scenario.hasProject)
        XCTAssertNil(scenario.context.project)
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
        let items = await dependencies.setup.items(for: scenario.context)
        XCTAssertEqual(items, FakePushAlertsSetup.catalog(connected: .stores))
        let allowed = await dependencies.permission.requestAuthorization()
        XCTAssertTrue(allowed)
    }

    func testTheFakeItemsFollowWhatIsConnected() {
        XCTAssertTrue(FakePushAlertsSetup.catalog(connected: .stores).repositories.isEmpty)
        XCTAssertEqual(FakePushAlertsSetup.catalog(connected: .stores).apps.count, 2)
        XCTAssertEqual(FakePushAlertsSetup.catalog(connected: .code).repositories.count, 3)
        XCTAssertTrue(FakePushAlertsSetup.catalog(connected: .code).apps.isEmpty)
        XCTAssertTrue(FakePushAlertsSetup.catalog(connected: .code).googlePlayApps.isEmpty)
        let both = FakePushAlertsSetup.catalog(connected: .both)
        XCTAssertEqual(both.repositories.map(\.fullPath), ["acme/checkout-ios", "acme/loyalty-android", "acme/platform-api"])
        XCTAssertEqual(both.apps.map(\.name), ["Checkout", "Loyalty"])
        XCTAssertEqual(both.projectName, "Checkout")
        XCTAssertNil(FakePushAlertsSetup.catalog(connected: .both, projectName: nil).projectName)
    }
}
