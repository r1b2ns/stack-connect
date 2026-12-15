import XCTest
@testable import StackConnect

/// The fake data mode's revenue: alerts on for the demo apps and a month of
/// events of every kind, so the Revenue screen's UI test states exist.
@MainActor
final class FakeRevenueCatalogTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_800_007_200))
    private var folder: URL!
    private var previousOverride: URL?

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FakeRevenueCatalogTests-\(UUID().uuidString)")
        previousOverride = AppStoreHookDirectory.directoryOverride
        AppStoreHookDirectory.directoryOverride = folder
    }

    override func tearDownWithError() throws {
        AppStoreHookDirectory.directoryOverride = previousOverride
        try? FileManager.default.removeItem(at: folder)
    }

    func testEveryKindHappenedInTheLastTwoHoursOnBothStores() {
        let events = FakeRevenueCatalog.events(clock: clock, includesGooglePlay: true)
        let recent = events.filter { $0.date >= clock.now.addingTimeInterval(-2 * 60 * 60) }

        for provider in RevenueEventProvider.allCases {
            XCTAssertEqual(Set(recent.filter { $0.provider == provider }.map(\.kind)), Set(RevenueEventKind.allCases), "\(provider)")
        }
        XCTAssertEqual(Set(events.map(\.id)).count, events.count, "Ids are unique")
        XCTAssertLessThanOrEqual(events.count, RevenueEventStore.maxCount)
        XCTAssertTrue(events.allSatisfy { $0.date > clock.date(daysAgo: 30) })
    }

    func testAppStoreEventsCarryPricesCountriesAndTransactionIds() {
        let appStore = FakeRevenueCatalog.events(clock: clock, includesGooglePlay: false)

        XCTAssertTrue(appStore.allSatisfy { $0.provider == .appStore && $0.appId == FakeRevenueCatalog.appStoreAppId })
        XCTAssertTrue(appStore.allSatisfy { $0.price != nil && $0.currency != nil && $0.storefront != nil && $0.transactionId != nil })
        XCTAssertGreaterThan(Set(appStore.compactMap(\.currency)).count, 1, "Some rows in another currency")
    }

    func testGooglePlayEventsCarryOrderIdsAndNoPrice() {
        let play = FakeRevenueCatalog.events(clock: clock, includesGooglePlay: true).filter { $0.provider == .googlePlay }

        XCTAssertFalse(play.isEmpty)
        XCTAssertTrue(play.allSatisfy { $0.price == nil && $0.orderId?.hasPrefix("GPA.") == true })
        XCTAssertTrue(play.allSatisfy { $0.appId == FakeRevenueCatalog.playPackageName })
    }

    func testSeedingTurnsAlertsOnAndWritesTheEvents() async {
        let webhooks = InMemoryAppStoreWebhookManager()

        FakeRevenueCatalog.seed(clock: clock, includesGooglePlay: true, webhooks: webhooks)
        FakeRevenueCatalog.seed(clock: clock, includesGooglePlay: true, webhooks: webhooks)

        let service = RevenueService()
        let northwind = AccountModel(id: FakeDataSeeder.AccountID.northwindAppStore, name: "Northwind Labs", providerType: .apple)
        let play = AccountModel(id: FakeDataSeeder.AccountID.northwindGooglePlay, name: "Northwind Labs", providerType: .googlePlay)
        let trailhead = RevenueTarget(provider: .appStore, account: northwind, appId: FakeRevenueCatalog.appStoreAppId, appName: "Trailhead")
        let ledger = RevenueTarget(provider: .appStore, account: northwind, appId: FakeAppStoreConnectCatalog.ledger.id, appName: "Ledger")
        let playTrailhead = RevenueTarget(provider: .googlePlay, account: play, appId: FakeRevenueCatalog.playPackageName, appName: "Trailhead")

        let trailheadOn = await service.alertsAreOn(for: trailhead)
        let ledgerOn = await service.alertsAreOn(for: ledger)
        let playOn = await service.alertsAreOn(for: playTrailhead)
        let events = await service.events(for: trailhead)
        XCTAssertTrue(trailheadOn)
        XCTAssertFalse(ledgerOn, "Ledger Pocket: the alerts-off gate")
        XCTAssertTrue(playOn)
        XCTAssertEqual(events.count, FakeRevenueCatalog.events(clock: clock, includesGooglePlay: false).count, "Seeding again replaces")
        XCTAssertEqual(AppStoreRevenueHookDirectory.shared.allEntries().count, 1)
        XCTAssertEqual(webhooks.serverNotificationURLsByApp[FakeRevenueCatalog.appStoreAppId]?.productionUrl,
                       FakeRevenueCatalog.appStoreHookURL, "Settings › Push reads the hook's URL back")
    }
}
