import XCTest
@testable import StackConnect

/// Stub of both reads of the Revenue screen.
private final class StubRevenueService: RevenueEventReading, RevenueAlertStatusReading, @unchecked Sendable {
    var stored: [RevenueEvent] = []
    var alertsOn = true

    func events(for target: RevenueTarget) async -> [RevenueEvent] {
        stored.filter { $0.provider == target.provider && $0.accountId == target.account.id && $0.appId == target.appId }
    }

    func alertsAreOn(for target: RevenueTarget) async -> Bool { alertsOn }
}

/// The per-app Revenue screen: gates, ranges at the midnight boundary,
/// tiles, the kind filter, the App Store estimate (refunds, currencies,
/// sandbox), Google Play's counts, rows and the detail sheet. Wording is
/// compared with the app's own strings (the test run may be in any
/// language); money and dates use an en_US locale and a UTC calendar.
@MainActor
final class RevenueViewModelTests: XCTestCase {

    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// 2027-01-15 10:00 UTC (a Friday).
    private let now = Date(timeIntervalSince1970: 1_800_007_200)
    private var midnight: Date { calendar.startOfDay(for: now) }

    private let apiKeyAccount = AccountModel(id: "acc", name: "Northwind", providerType: .apple)
    private let appleIdAccount = AccountModel(id: "acc", name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
    private let playAccount = AccountModel(id: "play", name: "Northwind", providerType: .googlePlay)

    private var service: StubRevenueService!

    override func setUp() {
        super.setUp()
        service = StubRevenueService()
    }

    private func appStoreTarget(_ account: AccountModel? = nil) -> RevenueTarget {
        RevenueTarget(provider: .appStore, account: account ?? apiKeyAccount, appId: "123", appName: "Trailhead")
    }

    private var playTarget: RevenueTarget {
        RevenueTarget(provider: .googlePlay, account: playAccount, appId: "com.acme.trail", appName: "Trail")
    }

    private func makeSUT(_ target: RevenueTarget? = nil, flags: FeatureFlags = .testing([.appleIdSignIn: true])) -> RevenueViewModel {
        RevenueViewModel(target: target ?? appStoreTarget(), events: service, alerts: service, featureFlags: flags,
                         now: { [now] in now }, calendar: calendar, locale: locale)
    }

    private func apple(_ id: String, _ kind: RevenueEventKind, at date: Date, price: Int64? = 9990, currency: String? = "USD",
                       storefront: String? = "DEU", product: String? = "pro.monthly", sandbox: Bool = false,
                       transactionId: String? = nil) -> RevenueEvent {
        RevenueEvent(id: id, provider: .appStore, accountId: "acc", appId: "123", kind: kind, productId: product, price: price,
                     currency: currency, storefront: storefront, transactionId: transactionId, isSandbox: sandbox, date: date)
    }

    private func play(_ id: String, _ kind: RevenueEventKind, at date: Date, product: String? = "pro.yearly",
                      orderId: String? = nil) -> RevenueEvent {
        RevenueEvent(id: id, provider: .googlePlay, accountId: "play", appId: "com.acme.trail", kind: kind, productId: product,
                     orderId: orderId, date: date)
    }

    private func minutesAgo(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    // MARK: - Gates

    func testAnApiKeyAccountWithAlertsOnShowsTheNumbers() async {
        let sut = makeSUT()
        await sut.load()

        XCTAssertNil(sut.uiState.gate)
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    func testAlertsOffShowsTheAlertsGate() async {
        service.alertsOn = false
        service.stored = [apple("a", .purchase, at: minutesAgo(5))]
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.gate, .alertsOff)
        XCTAssertTrue(sut.uiState.events.isEmpty)
    }

    func testAnAppleIdAccountNeedsAnApiKeyWhileTheFlagIsOn() async {
        let sut = makeSUT(appStoreTarget(appleIdAccount), flags: .testing([.appleIdSignIn: true]))
        await sut.load()

        XCTAssertEqual(sut.uiState.gate, .apiKeyRequired)
    }

    func testWithTheFlagOffAnAppleIdAccountNeverSeesTheApiKeyGate() async {
        service.alertsOn = false
        let sut = makeSUT(appStoreTarget(appleIdAccount), flags: .testing([.appleIdSignIn: false]))
        await sut.load()

        XCTAssertEqual(sut.uiState.gate, .alertsOff)
        XCTAssertFalse(RevenueViewModel.needsApiKey(appStoreTarget(appleIdAccount), featureFlags: .testing([.appleIdSignIn: false])))
    }

    func testGooglePlayHasNoApiKeyGate() async {
        let sut = makeSUT(playTarget, flags: .testing([.appleIdSignIn: true]))
        await sut.load()

        XCTAssertNil(sut.uiState.gate)
    }

    // MARK: - Ranges

    func testTodayStartsAtLocalMidnight() async {
        service.stored = [
            apple("today", .purchase, at: midnight),
            apple("yesterday", .purchase, at: midnight.addingTimeInterval(-1))
        ]
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.summary.eventsInRange.map(\.id), ["today"])
    }

    func testSevenDaysIsTheLast168Hours() async {
        let start = now.addingTimeInterval(-7 * 24 * 60 * 60)
        service.stored = [
            apple("in", .purchase, at: start),
            apple("out", .purchase, at: start.addingTimeInterval(-1)),
            apple("yesterday", .renewal, at: midnight.addingTimeInterval(-60))
        ]
        let sut = makeSUT()
        await sut.load()
        sut.select(.sevenDays)

        XCTAssertEqual(sut.uiState.summary.eventsInRange.map(\.id), ["yesterday", "in"])
        XCTAssertEqual(sut.uiState.summary.range, .sevenDays)
    }

    func testTheMidnightBoundaryFollowsTheCalendarsTimeZone() async {
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo") ?? .current
        // 10:00 UTC is 07:00 in São Paulo: 02:00 UTC (today in UTC) is
        // 23:00 yesterday there.
        service.stored = [apple("early", .purchase, at: now.addingTimeInterval(-8 * 60 * 60))]
        let sut = makeSUT()
        await sut.load()

        XCTAssertTrue(sut.uiState.summary.eventsInRange.isEmpty)
    }

    func testChangingTheRangeClearsTheSelectedKind() async {
        let sut = makeSUT()
        await sut.load()
        sut.toggle(.refund)

        sut.select(.sevenDays)

        XCTAssertNil(sut.uiState.selectedKind)
        XCTAssertFalse(sut.uiState.summary.isFiltered)
    }

    // MARK: - Filter

    func testTappingATileFiltersTheListAndTappingItAgainClearsIt() async {
        service.stored = [apple("sub", .newSubscription, at: minutesAgo(1)), apple("refund", .refund, at: minutesAgo(2))]
        let sut = makeSUT()
        await sut.load()

        sut.toggle(.refund)
        XCTAssertEqual(sut.uiState.summary.rows.map(\.id), ["refund"])
        XCTAssertEqual(sut.uiState.summary.activityTitle, RevenueEventKind.refund.pluralTitle)
        XCTAssertEqual(sut.uiState.summary.tiles.filter(\.isSelected).map(\.kind), [.refund])
        XCTAssertTrue(sut.uiState.summary.isFiltered)

        sut.toggle(.refund)
        XCTAssertEqual(sut.uiState.summary.rows.map(\.id), ["sub", "refund"])
        XCTAssertFalse(sut.uiState.summary.isFiltered)
    }

    func testShowAllClearsTheFilter() async {
        let sut = makeSUT()
        await sut.load()
        sut.toggle(.purchase)

        sut.clearKind()

        XCTAssertNil(sut.uiState.selectedKind)
        XCTAssertEqual(sut.uiState.summary.activityTitle, String(localized: "Activity"))
    }

    func testTheListShowsTheNewest15() async {
        service.stored = (0..<20).map { apple("e\($0)", .renewal, at: minutesAgo(Double($0 + 1))) }
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.summary.rows.count, 15)
        XCTAssertEqual(sut.uiState.summary.rows.first?.id, "e0")
        XCTAssertEqual(sut.uiState.summary.tiles.first { $0.kind == .renewal }?.count, 20)
    }

    // MARK: - App Store estimate

    func testTheEstimateIsSalesMinusRefunds() async {
        service.stored = [
            apple("sub", .newSubscription, at: minutesAgo(1), price: 9990),
            apple("renew", .renewal, at: minutesAgo(2), price: 1990),
            apple("buy", .purchase, at: minutesAgo(3), price: 24990),
            apple("refund", .refund, at: minutesAgo(4), price: 1990),
            apple("cancel", .cancellation, at: minutesAgo(5), price: 9990),
            apple("billing", .billingProblem, at: minutesAgo(6), price: 9990)
        ]
        let sut = makeSUT()
        await sut.load()
        let summary = sut.uiState.summary

        XCTAssertEqual(summary.headline, "$34.98")
        XCTAssertEqual(summary.headlineCurrency, "USD")
        let tiles = Dictionary(uniqueKeysWithValues: summary.tiles.map { ($0.kind, $0) })
        XCTAssertEqual(summary.tiles.map(\.kind), RevenueEventKind.allCases)
        XCTAssertEqual(tiles[.newSubscription]?.caption, "$9.99")
        XCTAssertEqual(tiles[.renewal]?.caption, "$1.99")
        XCTAssertEqual(tiles[.purchase]?.caption, "$24.99")
        XCTAssertEqual(tiles[.refund]?.caption, "\u{2212}$1.99")
        XCTAssertEqual(tiles[.cancellation]?.caption, String(localized: "Won’t renew"))
        XCTAssertEqual(tiles[.billingProblem]?.caption, String(localized: "Payment failed"))
        XCTAssertTrue(summary.tiles.allSatisfy { $0.count == 1 })
    }

    func testMoreRefundsThanSalesIsANegativeEstimate() async {
        service.stored = [apple("buy", .purchase, at: minutesAgo(1), price: 990), apple("refund", .refund, at: minutesAgo(2), price: 24990)]
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.summary.headline, "\u{2212}$24.00")
    }

    func testNoRefundIsAPlainZero() async {
        service.stored = [apple("buy", .purchase, at: minutesAgo(1))]
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.summary.tiles.first { $0.kind == .refund }?.caption, "$0.00")
    }

    /// Mixed currencies: the headline uses the currency most events carry
    /// and leaves the others out (their rows keep their own amount).
    func testMixedCurrenciesUseTheMostFrequentOne() async {
        service.stored = [
            apple("eur1", .purchase, at: minutesAgo(1), price: 4990, currency: "EUR"),
            apple("eur2", .purchase, at: minutesAgo(2), price: 1000, currency: "EUR"),
            apple("usd", .purchase, at: minutesAgo(3), price: 99_990, currency: "USD")
        ]
        let sut = makeSUT()
        await sut.load()
        let summary = sut.uiState.summary

        XCTAssertEqual(summary.headlineCurrency, "EUR")
        XCTAssertEqual(summary.headline, "€5.99", "4.99 + 1.00 EUR; the USD purchase is left out")
        XCTAssertEqual(summary.rows.first { $0.id == "usd" }?.amount, "$99.99")
    }

    /// Regression: a tile whose only sale was in another currency than the
    /// headline's showed "€0.00" next to a count of 1 (fake data's USD
    /// renewal on a euro day). Each currency is summed on its own now, the
    /// headline's first.
    func testATileSumsEachCurrencyOfItsSales() async {
        service.stored = [
            apple("eur1", .newSubscription, at: minutesAgo(1), price: 9990, currency: "EUR"),
            apple("eur2", .newSubscription, at: minutesAgo(2), price: 1990, currency: "EUR"),
            apple("usd", .newSubscription, at: minutesAgo(3), price: 1990, currency: "USD"),
            apple("renewal", .renewal, at: minutesAgo(4), price: 1990, currency: "USD"),
            apple("refundEur", .refund, at: minutesAgo(5), price: 1990, currency: "EUR"),
            apple("refundBrl", .refund, at: minutesAgo(6), price: 9900, currency: "BRL")
        ]
        let sut = makeSUT()
        await sut.load()
        let tiles = Dictionary(uniqueKeysWithValues: sut.uiState.summary.tiles.map { ($0.kind, $0) })

        XCTAssertEqual(sut.uiState.summary.headlineCurrency, "EUR")
        XCTAssertEqual(tiles[.newSubscription]?.caption, "€11.98 + $1.99")
        XCTAssertEqual(tiles[.renewal]?.caption, "$1.99", "Never €0.00 for a USD-only renewal")
        XCTAssertEqual(tiles[.refund]?.caption, "\u{2212}€1.99 + \u{2212}R$9.90")
        XCTAssertEqual(tiles[.purchase]?.caption, "€0.00", "No sale: zero in the headline's currency")
    }

    func testTheNoteSaysWhenSalesInOtherCurrenciesAreLeftOut() async {
        let estimate = String(localized: "Estimate: list prices of the sales below, minus refunds, before Apple’s commission and taxes.")
        let leftOut = String(localized: "Sales in other currencies are not included.")
        service.stored = [apple("eur", .purchase, at: minutesAgo(1), currency: "EUR"),
                          apple("eur2", .purchase, at: minutesAgo(2), currency: "EUR"),
                          apple("usd", .renewal, at: minutesAgo(3), currency: "USD")]
        let mixed = makeSUT()
        await mixed.load()
        service.stored = [apple("eur", .purchase, at: minutesAgo(1), currency: "EUR"),
                          apple("usdCancel", .cancellation, at: minutesAgo(2), currency: "USD"),
                          apple("usdSandbox", .purchase, at: minutesAgo(3), currency: "USD", sandbox: true)]
        let single = makeSUT()
        await single.load()

        XCTAssertEqual(mixed.uiState.summary.headlineNote, estimate + " " + leftOut)
        XCTAssertEqual(single.uiState.summary.headlineCurrency, "EUR", "Only sales and refunds pick the headline's currency")
        XCTAssertEqual(single.uiState.summary.headlineNote, estimate,
                       "A cancellation or a sandbox purchase in another currency adds nothing to leave out")
    }

    func testATieBetweenCurrenciesPicksTheFirstAlphabetically() {
        let events = [apple("u", .purchase, at: now, currency: "USD"), apple("e", .purchase, at: now, currency: "EUR")]

        XCTAssertEqual(RevenueSummary.headlineCurrency(of: events, fallback: [], locale: locale), "EUR")
    }

    func testAnEmptyPeriodUsesTheAppsUsualCurrency() async {
        service.stored = [apple("old", .purchase, at: minutesAgo(3 * 24 * 60), currency: "BRL")]
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.summary.headlineCurrency, "BRL")
        XCTAssertEqual(sut.uiState.summary.headline, "R$0.00")
        XCTAssertTrue(sut.uiState.summary.rows.isEmpty)
    }

    func testWithoutAnyEventTheLocalesCurrencyIsUsed() {
        XCTAssertEqual(RevenueSummary.headlineCurrency(of: [], fallback: [], locale: locale), "USD")
    }

    func testSandboxPurchasesAreListedButNotAddedUp() async {
        service.stored = [apple("real", .purchase, at: minutesAgo(1), price: 990),
                          apple("test", .purchase, at: minutesAgo(2), price: 50_000, sandbox: true)]
        let sut = makeSUT()
        await sut.load()
        let summary = sut.uiState.summary

        XCTAssertEqual(summary.headline, "$0.99")
        XCTAssertEqual(summary.tiles.first { $0.kind == .purchase }?.count, 2)
        XCTAssertTrue(summary.rows.first { $0.id == "test" }?.subtitle.hasPrefix(String(localized: "Sandbox")) ?? false)
    }

    // MARK: - App Store rows

    func testAnAppStoreRowNamesTheProductTheCountryAndTheAmount() async {
        service.stored = [apple("refund", .refund, at: minutesAgo(12), price: 1990), apple("cancel", .cancellation, at: minutesAgo(13))]
        let sut = makeSUT()
        await sut.load()
        let refund = sut.uiState.summary.rows[0]
        let cancel = sut.uiState.summary.rows[1]

        XCTAssertEqual(refund.title, RevenueEventKind.refund.singularTitle)
        XCTAssertEqual(refund.subtitle, "pro.monthly · \(RevenueSummary.countryName("DEU", locale: locale))")
        XCTAssertEqual(RevenueSummary.countryName("DEU", locale: locale), "Germany")
        XCTAssertEqual(refund.amount, "\u{2212}$1.99")
        XCTAssertTrue(refund.isNegative)
        XCTAssertTrue(refund.when.contains("12"))
        XCTAssertNil(cancel.amount, "A cancellation has no amount")
        XCTAssertFalse(cancel.isNegative)
    }

    func testARowWithoutProductNorCountryNamesTheApp() {
        let event = apple("x", .purchase, at: now, storefront: nil, product: nil)

        XCTAssertEqual(RevenueSummary.subtitle(of: event, appName: "Trailhead", locale: locale), "Trailhead")
    }

    func testAnUnknownStorefrontShowsItsCode() {
        XCTAssertEqual(RevenueSummary.countryName("ZZZ", locale: locale), "ZZZ")
    }

    // MARK: - When

    private var timeStyle: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.locale = locale
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return style
    }

    func testWhenAnEventHappened() {
        let format = RevenueFormat(locale: locale, calendar: calendar)

        XCTAssertEqual(format.when(now.addingTimeInterval(-20), now: now), String(localized: "Now"))
        XCTAssertEqual(format.when(minutesAgo(59), now: now), String(localized: "\(59) min ago"))
        // The time's spacing follows the OS (U+202F before AM).
        XCTAssertEqual(format.when(minutesAgo(60), now: now), minutesAgo(60).formatted(timeStyle))
        XCTAssertTrue(format.when(minutesAgo(60), now: now).hasPrefix("9:00"))
        XCTAssertEqual(format.when(midnight.addingTimeInterval(-1), now: now), String(localized: "Yesterday"))
        XCTAssertEqual(format.when(midnight.addingTimeInterval(-24 * 60 * 60 - 1), now: now), "Wed 13")
    }

    // MARK: - Google Play

    func testGooglePlayCountsSalesAndShowsNoAmount() async {
        service.stored = [
            play("sub", .newSubscription, at: minutesAgo(1)),
            play("renew", .renewal, at: minutesAgo(2)),
            play("buy", .purchase, at: minutesAgo(3)),
            play("refund", .refund, at: minutesAgo(4)),
            play("cancel", .cancellation, at: minutesAgo(5))
        ]
        let sut = makeSUT(playTarget)
        await sut.load()
        let summary = sut.uiState.summary

        XCTAssertEqual(summary.headline, String(localized: "\(3) sales"))
        XCTAssertTrue(summary.headline.contains("3"))
        XCTAssertNil(summary.headlineCurrency)
        let tiles = Dictionary(uniqueKeysWithValues: summary.tiles.map { ($0.kind, $0) })
        XCTAssertNil(tiles[.newSubscription]?.caption)
        XCTAssertNil(tiles[.refund]?.caption)
        XCTAssertEqual(tiles[.cancellation]?.caption, String(localized: "Won’t renew"))
        XCTAssertEqual(tiles[.billingProblem]?.caption, String(localized: "Payment failed"))
        XCTAssertTrue(summary.rows.allSatisfy { $0.amount == nil })
        XCTAssertEqual(summary.rows.first?.subtitle, "pro.yearly")
    }

    func testAGooglePlayRowWithoutProductNamesTheApp() async {
        service.stored = [play("sub", .newSubscription, at: minutesAgo(1), product: nil)]
        let sut = makeSUT(playTarget)
        await sut.load()

        XCTAssertEqual(sut.uiState.summary.rows.first?.subtitle, "Trail")
    }

    func testTheSalesHeadlineIsPluralised() {
        let one = RevenueSummary(provider: .googlePlay, appName: "Trail", events: [play("a", .purchase, at: now)], range: .today,
                                 selectedKind: nil, now: now, calendar: calendar, locale: locale)
        XCTAssertEqual(one.headline, String(localized: "\(1) sales"))
    }

    func testTheFooterAndNoteFollowTheStore() async {
        let appStore = makeSUT()
        await appStore.load()
        let googlePlay = makeSUT(playTarget)
        await googlePlay.load()

        XCTAssertNotEqual(appStore.uiState.summary.footer, googlePlay.uiState.summary.footer)
        XCTAssertNotEqual(appStore.uiState.summary.headlineNote, googlePlay.uiState.summary.headlineNote)
    }

    // MARK: - Detail

    func testTheAppStoreDetailListsProductPriceCountryDateAndTransaction() async {
        service.stored = [apple("sub", .newSubscription, at: minutesAgo(1), transactionId: "2000000123")]
        let sut = makeSUT()
        await sut.load()

        sut.openEvent(id: "sub")

        let detail = try? XCTUnwrap(sut.uiState.detail)
        XCTAssertEqual(detail?.title, RevenueEventKind.newSubscription.singularTitle)
        XCTAssertEqual(detail?.rows.map(\.key), ["product", "price", "country", "date", "transactionId"])
        XCTAssertEqual(detail?.rows.map(\.value), ["pro.monthly", "$9.99", "Germany", RevenueFormat(locale: locale, calendar: calendar).detailDate(minutesAgo(1)), "2000000123"])
        let date = detail?.rows.first { $0.key == "date" }?.value ?? ""
        XCTAssertTrue(date.contains("Jan 15") && date.contains("9:59"), date)

        sut.closeDetail()
        XCTAssertNil(sut.uiState.detail)
    }

    func testTheIdRowIsLeftOutWhenUnknown() {
        let detail = RevenueSummary.detail(of: apple("x", .purchase, at: now), calendar: calendar, locale: locale)

        XCTAssertFalse(detail.rows.contains { $0.key == "transactionId" || $0.key == "orderId" })
    }

    func testTheGooglePlayDetailHasNoPriceNorCountryAndShowsTheOrderId() {
        let detail = RevenueSummary.detail(of: play("x", .renewal, at: now, orderId: "GPA.1234-5678"), calendar: calendar, locale: locale)

        XCTAssertEqual(detail.rows.map(\.key), ["product", "date", "orderId"])
        XCTAssertEqual(detail.rows.last?.value, "GPA.1234-5678")
    }

    func testASandboxDetailSaysSo() {
        let detail = RevenueSummary.detail(of: apple("x", .purchase, at: now, sandbox: true), calendar: calendar, locale: locale)

        XCTAssertTrue(detail.rows.contains { $0.key == "environment" })
    }

    func testOpeningAnUnknownEventDoesNothing() async {
        let sut = makeSUT()
        await sut.load()

        sut.openEvent(id: "gone")

        XCTAssertNil(sut.uiState.detail)
    }
}

/// `RevenueService`: the App Group reads behind the screen.
final class RevenueServiceTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RevenueServiceTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func service() -> RevenueService {
        RevenueService(events: RevenueEventStore(fileURL: folder.appendingPathComponent(RevenueEventStore.fileName)),
                       appStoreHooks: AppStoreRevenueHookDirectory(fileURL: folder.appendingPathComponent(AppStoreRevenueHookDirectory.fileName)),
                       playHooks: GooglePlayRevenueHookDirectory(fileURL: folder.appendingPathComponent(GooglePlayRevenueHookDirectory.fileName)))
    }

    private let apple = AccountModel(id: "acc", name: "Northwind", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Northwind", providerType: .googlePlay)

    func testAppStoreAlertsAreOnPerApp() async throws {
        try AppStoreRevenueHookDirectory(fileURL: folder.appendingPathComponent(AppStoreRevenueHookDirectory.fileName)).write([
            AppStoreRevenueHookEntry(hookId: "h", accountId: "acc", appId: "123", appName: "Trailhead", url: "https://relay.test/h",
                                     enabledAt: Date())
        ])

        let on = await service().alertsAreOn(for: RevenueTarget(provider: .appStore, account: apple, appId: "123", appName: "Trailhead"))
        let off = await service().alertsAreOn(for: RevenueTarget(provider: .appStore, account: apple, appId: "456", appName: "Ledger"))

        XCTAssertTrue(on)
        XCTAssertFalse(off)
    }

    func testGooglePlayAlertsAreOnPerAccount() async throws {
        let target = RevenueTarget(provider: .googlePlay, account: play, appId: "com.acme.trail", appName: "Trail")
        let before = await service().alertsAreOn(for: target)
        try GooglePlayRevenueHookDirectory(fileURL: folder.appendingPathComponent(GooglePlayRevenueHookDirectory.fileName)).write([
            GooglePlayRevenueHookEntry(hookId: "p", accountId: "play", projectId: "proj", subscriptionId: "sub", apps: [],
                                       categories: [:], enabledAt: Date(), testReceived: false, lastTestAt: nil)
        ])
        let after = await service().alertsAreOn(for: target)

        XCTAssertFalse(before)
        XCTAssertTrue(after)
    }

    func testReadsTheEventsOfTheTargetOnly() async throws {
        let store = RevenueEventStore(fileURL: folder.appendingPathComponent(RevenueEventStore.fileName))
        try store.append([
            RevenueEvent(id: "mine", provider: .appStore, accountId: "acc", appId: "123", kind: .purchase, date: Date()),
            RevenueEvent(id: "other", provider: .appStore, accountId: "acc", appId: "456", kind: .purchase, date: Date())
        ])

        let events = await service().events(for: RevenueTarget(provider: .appStore, account: apple, appId: "123", appName: "Trailhead"))

        XCTAssertEqual(events.map(\.id), ["mine"])
    }
}
