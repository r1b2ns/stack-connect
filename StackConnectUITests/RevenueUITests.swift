import XCTest

/// The per-app Revenue screen (flag `ciLiveActivity`, prototype
/// `Revenue.dc.html`) on fake data (`FakeRevenueCatalog`): App Store and
/// Google Play populated, the tile filter, the detail sheet, the alerts-off
/// gate (Ledger Pocket has no revenue hook), the Apple ID gate (flag
/// `appleIdSignIn` ON; no Revenue row with it OFF), and the entry points
/// (the app details' Revenue rows, the `stackconnect://revenue/…` link).
/// In English; amounts are checked by their currency sign, not their value
/// (the fake events move with the clock).
final class RevenueUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - App Store

    func testAppStoreShowsTheEstimateTilesAndActivity() {
        app = .launchedForRevenue()
        app.openRevenueOfAppStoreApp(account: "Northwind Labs, API Key · Admin", app: "Trailhead")

        XCTAssertTrue(app.navigationBars["Revenue"].exists, "Large title \"Revenue\"")
        XCTAssertEqual(app.element("revenue.badge").label, "App Store")
        XCTAssertEqual(app.element("revenue.appText").label, "Trailhead")
        let range = app.segmentedControls["revenue.range"]
        XCTAssertTrue(range.exists)
        XCTAssertTrue(range.buttons["Today"].isSelected)
        XCTAssertTrue(range.buttons["7 Days"].exists)

        XCTAssertTrue(app.staticTexts["Today so far"].exists)
        XCTAssertTrue(app.element("revenue.headline").label.containsCurrencySign, "The headline is an amount: \(app.element("revenue.headline").label)")
        XCTAssertTrue(app.staticText(beginningWith: "Estimate: list prices of the sales below, minus refunds, before Apple’s commission and taxes.").exists)

        let money = ["newSubscription": "New subscriptions", "renewal": "Renewals", "purchase": "Purchases", "refund": "Refunds"]
        for (kind, label) in money {
            let tile = app.buttons["revenue.tile.\(kind)"]
            XCTAssertTrue(tile.exists, label)
            XCTAssertTrue(tile.label.contains(label), tile.label)
            XCTAssertTrue(tile.label.containsCurrencySign, "\(label) shows its amount: \(tile.label)")
        }
        XCTAssertTrue(app.buttons["revenue.tile.refund"].label.contains("\u{2212}"), "Refunds show a minus sign")
        assertTile("cancellation", label: "Cancellations", caption: "Won’t renew")
        assertTile("billingProblem", label: "Billing problems", caption: "Payment failed")

        app.reveal(app.element("revenue.activityTitle"))
        XCTAssertEqual(app.element("revenue.activityTitle").label, "Activity")
        XCTAssertFalse(app.buttons["revenue.showAll"].exists)
        XCTAssertTrue(app.buttons["revenue.row.0"].exists, "Today's alerts are listed")
        app.reveal(app.element("revenue.footer"))
        XCTAssertEqual(app.element("revenue.footer").label, "From the revenue alerts this iPhone received.")

        app.swipeDown()
        app.swipeDown()
        range.buttons["7 Days"].tap()
        XCTAssertTrue(app.staticTexts["Last 7 days"].waitForExistence(timeout: 5))
        XCTAssertTrue(range.buttons["7 Days"].isSelected)
    }

    // MARK: - Google Play

    func testGooglePlayShowsSalesWithoutAmounts() {
        app = .launchedForRevenue()
        app.openRevenueOfGooglePlayApp(app: "Trailhead")

        XCTAssertEqual(app.element("revenue.badge").label, "Google Play")
        XCTAssertEqual(app.element("revenue.appText").label, "com.northwind.trailhead")
        let headline = app.element("revenue.headline").label
        XCTAssertTrue(headline.hasSuffix(" sales") || headline.hasSuffix(" sale"), "N sales: \(headline)")
        XCTAssertFalse(headline.containsCurrencySign)
        XCTAssertTrue(app.staticTexts["New subscriptions, renewals and purchases. Google’s alerts carry no price."].exists)

        for kind in ["newSubscription", "renewal", "purchase", "refund"] {
            let tile = app.buttons["revenue.tile.\(kind)"]
            XCTAssertTrue(tile.exists, kind)
            XCTAssertFalse(tile.label.containsCurrencySign, "No amount on Google Play: \(tile.label)")
        }
        assertTile("cancellation", label: "Cancellations", caption: "Won’t renew")
        assertTile("billingProblem", label: "Billing problems", caption: "Payment failed")

        app.reveal(app.element("revenue.footer"))
        XCTAssertEqual(app.element("revenue.footer").label,
                       "From the revenue alerts this iPhone received. Prices and countries come in a later version.")
    }

    // MARK: - Filter

    func testATileFiltersTheActivity() {
        app = .launchedForRevenue()
        app.openRevenueOfAppStoreApp(account: "Northwind Labs, API Key · Admin", app: "Trailhead")
        app.segmentedControls["revenue.range"].buttons["7 Days"].tap()

        let refunds = app.buttons["revenue.tile.refund"]
        refunds.tap()
        XCTAssertTrue(refunds.isSelected, "The selected tile")
        app.reveal(app.element("revenue.activityTitle"))
        XCTAssertEqual(app.element("revenue.activityTitle").label, "Refunds")
        XCTAssertTrue(app.buttons["revenue.showAll"].exists, "Show All while filtered")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "revenue.row."))
        XCTAssertGreaterThan(rows.count, 0)
        for row in rows.allElementsBoundByIndex {
            XCTAssertTrue(row.label.hasPrefix("Refund,"), "Only refunds: \(row.label)")
        }

        app.buttons["revenue.showAll"].tap()
        XCTAssertEqual(app.element("revenue.activityTitle").label, "Activity")
        XCTAssertFalse(app.buttons["revenue.showAll"].exists)

        app.swipeDown()
        app.swipeDown()
        refunds.tap()
        XCTAssertTrue(refunds.isSelected)
        refunds.tap()
        XCTAssertFalse(refunds.isSelected, "Tapping the selected tile again clears it")
        XCTAssertFalse(app.buttons["revenue.showAll"].exists)
        XCTAssertEqual(app.element("revenue.activityTitle").label, "Activity")
    }

    // MARK: - Detail

    func testAnAppStoreEventOpensItsDetail() {
        app = .launchedForRevenue()
        app.openRevenueOfAppStoreApp(account: "Northwind Labs, API Key · Admin", app: "Trailhead")

        let row = app.buttons["revenue.row.0"]
        app.reveal(row)
        let kind = row.label.components(separatedBy: ",").first ?? ""
        row.tap()

        XCTAssertTrue(app.navigationBars[kind].waitForExistence(timeout: 5), "The sheet's title is the kind (\(kind))")
        for key in ["product", "price", "country", "date", "transactionId"] {
            XCTAssertTrue(app.element("revenue.detail.\(key)").exists, key)
        }
        XCTAssertTrue(app.element("revenue.detail.product").label.contains("Product"))
        XCTAssertTrue(app.element("revenue.detail.price").label.containsCurrencySign)
        XCTAssertTrue(app.element("revenue.detail.transactionId").label.contains("Transaction ID"))
        XCTAssertFalse(app.element("revenue.detail.orderId").exists)

        app.buttons["revenue.detail.done"].tap()
        XCTAssertTrue(app.navigationBars[kind].waitForNonExistence(timeout: 5), "Done closes the sheet")
        XCTAssertTrue(app.element("revenue.screen").exists)
    }

    func testAGooglePlayEventHasAnOrderIdAndNoPrice() {
        app = .launchedForRevenue()
        app.openRevenueOfGooglePlayApp(app: "Trailhead")

        let row = app.buttons["revenue.row.0"]
        app.reveal(row)
        let kind = row.label.components(separatedBy: ",").first ?? ""
        row.tap()

        XCTAssertTrue(app.navigationBars[kind].waitForExistence(timeout: 5))
        XCTAssertTrue(app.element("revenue.detail.product").exists)
        XCTAssertTrue(app.element("revenue.detail.date").exists)
        XCTAssertTrue(app.element("revenue.detail.orderId").label.contains("Order ID"))
        XCTAssertFalse(app.element("revenue.detail.price").exists, "Google Play's alerts carry no price")
        XCTAssertFalse(app.element("revenue.detail.country").exists)
        XCTAssertFalse(app.element("revenue.detail.transactionId").exists)

        app.buttons["revenue.detail.done"].tap()
        XCTAssertTrue(app.navigationBars[kind].waitForNonExistence(timeout: 5))
    }

    // MARK: - Gates

    func testAlertsOffShowsTheGateWhoseButtonOpensPushSettings() {
        app = .launchedForRevenue()
        app.openRevenueOfAppStoreApp(account: "Northwind Labs, API Key · Admin", app: "Ledger Pocket")

        XCTAssertTrue(app.element("revenue.gate.alertsOff").waitForExistence(timeout: 10))
        XCTAssertEqual(app.element("gateCard.title").label, "See sales as they happen")
        XCTAssertTrue(app.staticTexts["Turn on revenue alerts to list new subscriptions, purchases, refunds and cancellations here."].exists)
        XCTAssertTrue(app.staticTexts["Part of StackConnect Push. Lists sales from the moment alerts are on."].exists)
        XCTAssertFalse(app.element("revenue.headline").exists, "No numbers behind the gate")
        let button = app.buttons["revenue.gate.button"]
        XCTAssertEqual(button.label, "Turn On Revenue Alerts")

        button.tap()
        XCTAssertTrue(app.staticText(beginningWith: "Get a notification the moment App Store Connect reports a change").waitForExistence(timeout: 15),
                      "The App Store Connect push settings")
        XCTAssertTrue(app.navigationBars["Northwind Labs"].exists, "Scoped to the app's account")
    }

    func testAnAppleIdAccountNeedsAnApiKey() {
        app = .launchedForRevenue(appleIdSession: true, appleIdSignIn: true)
        app.openRevenueOfAppStoreApp(account: "Jordan Avery", app: "Tide Tables")

        XCTAssertTrue(app.element("revenue.gate.apiKeyRequired").waitForExistence(timeout: 10))
        XCTAssertEqual(app.element("gateCard.title").label, "Needs an API key")
        XCTAssertTrue(app.staticTexts["This account signs in with an Apple ID. Revenue alerts need an App Store Connect API key to tell Apple where to send sales."].exists)
        XCTAssertTrue(app.staticTexts["Your Apple ID keeps working for everything else."].exists)
        let button = app.buttons["revenue.gate.button"]
        XCTAssertEqual(button.label, "Add API Key")

        button.tap()
        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForExistence(timeout: 10), "The team API key form")
        XCTAssertFalse(app.buttons["accountWizard.switchToEmailAndPassword"].exists, "No email and password on this entry")
    }

    func testWithAppleIdSignInOffAnAppleIdAccountHasNoRevenueRow() {
        app = .launchedForRevenue(appleIdSession: true, appleIdSignIn: false)
        app.openAccount(containing: "Jordan Avery")
        app.openApp("Tide Tables")
        XCTAssertTrue(app.buttons["appDetail.analytics"].waitForExistence(timeout: 15) || app.swipeUntil(app.buttons["appDetail.analytics"]),
                      "The App Detail")
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(app.buttons["appDetail.revenue"].exists, "No Apple ID entry point while appleIdSignIn is OFF")
    }

    // MARK: - Entry

    /// A closed app opened by the link: `app.open(_:)` terminates the app
    /// and launches it again with the URL. That launch must not wipe the
    /// fake store (`-StackFakeDataReset`), or the apps the first sync
    /// stored are gone and the link falls back to the Home, as it would on
    /// a device that never synced the app.
    func testTheRevenueLinkOpensTheScreenOnAColdLaunch() {
        app = .launchedForRevenue()
        app.storeTheAppStoreApps()
        app.launchArguments = XCUIApplication.revenueArguments(reset: false)

        app.open(Self.revenueLink)

        assertTheLinkOpenedTrailheadsRevenue()
    }

    /// A running app opened by the link (a notification tap, Safari): the
    /// system opens it without a new launch. The launch arguments still ask
    /// for a reset, so a relaunch would lose the stored apps and fail here.
    func testTheRevenueLinkOpensTheScreenInARunningApp() {
        app = .launchedForRevenue()
        app.storeTheAppStoreApps()

        XCUIDevice.shared.system.open(Self.revenueLink)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let confirm = springboard.buttons["Open"]
        if confirm.waitForExistence(timeout: 3) {
            confirm.tap()
        }

        assertTheLinkOpenedTrailheadsRevenue()
    }

    private static let revenueLink = URL(string: "stackconnect://revenue/fake.asc.northwind/6479201101")!

    private func assertTheLinkOpenedTrailheadsRevenue(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element("revenue.screen").waitForExistence(timeout: 20), "The link opens the Revenue screen", file: file, line: line)
        XCTAssertEqual(app.element("revenue.badge").label, "App Store", file: file, line: line)
        XCTAssertEqual(app.element("revenue.appText").label, "Trailhead", file: file, line: line)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["appDetail.analytics"].waitForExistence(timeout: 10) || app.swipeUntil(app.buttons["appDetail.analytics"]),
                      "Back goes to the app's detail", file: file, line: line)
    }

    // MARK: - Helpers

    private func assertTile(_ kind: String, label: String, caption: String, file: StaticString = #filePath, line: UInt = #line) {
        let tile = app.buttons["revenue.tile.\(kind)"]
        XCTAssertTrue(tile.exists, label, file: file, line: line)
        XCTAssertTrue(tile.label.contains(label), tile.label, file: file, line: line)
        XCTAssertTrue(tile.label.contains(caption), tile.label, file: file, line: line)
    }
}

private extension String {
    /// An amount: the fake App Store events are in euros, dollars, reais
    /// and yen.
    var containsCurrencySign: Bool {
        ["€", "$", "¥"].contains { contains($0) }
    }
}

private extension XCUIApplication {

    /// A freshly seeded fake store with Google Play and push (the Revenue
    /// rows), in English, without the connection guide.
    static func launchedForRevenue(appleIdSession: Bool = false, appleIdSignIn: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = revenueArguments(reset: true, appleIdSession: appleIdSession, appleIdSignIn: appleIdSignIn)
        app.launch()
        return app
    }

    /// `reset`: wipe and seed the fake store at launch.
    static func revenueArguments(reset: Bool, appleIdSession: Bool = false, appleIdSignIn: Bool = true) -> [String] {
        [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", reset ? "YES" : "NO",
            "-StackFakeAppleIdSession", appleIdSession ? "YES" : "NO",
            "-featureFlag.ciLiveActivity", "YES",
            "-featureFlag.googlePlayAccounts", "YES",
            "-featureFlag.appleIdSignIn", appleIdSignIn ? "YES" : "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
    }

    /// The fake App Store account's apps come from its first sync (the
    /// seed stores accounts only): opening Trailhead's detail proves its
    /// `AppModel` is stored, which is what a link resolves.
    func storeTheAppStoreApps(file: StaticString = #filePath, line: UInt = #line) {
        openAccount(exactly: "Northwind Labs, API Key · Admin", file: file, line: line)
        openApp("Trailhead", file: file, line: line)
        XCTAssertTrue(buttons["appDetail.analytics"].waitForExistence(timeout: 15) || swipeUntil(buttons["appDetail.analytics"]),
                      "Trailhead's App Detail", file: file, line: line)
    }

    func staticText(beginningWith prefix: String) -> XCUIElement {
        staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Home › Accounts › the account row whose label contains `text`.
    func openAccount(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let accounts = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row", file: file, line: line)
        accounts.tap()
        let row = buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The \"\(text)\" account", file: file, line: line)
        row.tap()
    }

    /// Home › Accounts › the account row labelled exactly `label`.
    func openAccount(exactly label: String, file: StaticString = #filePath, line: UInt = #line) {
        let accounts = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row", file: file, line: line)
        accounts.tap()
        let row = buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The \"\(label)\" account", file: file, line: line)
        row.tap()
    }

    func openApp(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The \"\(name)\" app", file: file, line: line)
        row.tap()
    }

    /// Accounts › `account` › `app` › its App Detail's Revenue row.
    func openRevenueOfAppStoreApp(account: String, app appName: String, file: StaticString = #filePath, line: UInt = #line) {
        if account.contains(",") {
            openAccount(exactly: account, file: file, line: line)
        } else {
            openAccount(containing: account, file: file, line: line)
        }
        openApp(appName, file: file, line: line)
        openRevenueRow("appDetail.revenue", file: file, line: line)
    }

    /// Accounts › Northwind Labs (Google Play) › `app` › Revenue.
    func openRevenueOfGooglePlayApp(app appName: String, file: StaticString = #filePath, line: UInt = #line) {
        openAccount(exactly: "Northwind Labs, Service Account Key", file: file, line: line)
        openApp(appName, file: file, line: line)
        openRevenueRow("googlePlayAppDetail.revenue", file: file, line: line)
    }

    private func openRevenueRow(_ identifier: String, file: StaticString, line: UInt) {
        let row = buttons[identifier].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15) || swipeUntil(row), "The Revenue row", file: file, line: line)
        _ = swipeUntil(row)
        XCTAssertTrue(row.label.contains("Revenue"), row.label, file: file, line: line)
        row.tap()
        XCTAssertTrue(descendants(matching: .any)["revenue.screen"].firstMatch.waitForExistence(timeout: 15),
                      "The Revenue screen", file: file, line: line)
    }

    /// Swipes up until `element` exists and can be tapped (at most 8).
    @discardableResult
    func swipeUntil(_ element: XCUIElement) -> Bool {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 8 {
            swipeUp()
            swipes += 1
        }
        return element.exists && element.isHittable
    }

    /// Scrolls `element` into view.
    func reveal(_ element: XCUIElement) {
        swipeUntil(element)
    }
}
