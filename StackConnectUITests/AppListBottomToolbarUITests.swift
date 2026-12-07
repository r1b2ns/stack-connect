import XCTest

/// Regression: the App Store app list, the Google Play app list and App
/// Detail used a bottom toolbar (`.bottomBar`) inside the Apps tab, and on
/// iOS 26 its Liquid Glass buttons were drawn over the tab bar. Their actions
/// now live in the navigation bar (the gear, favorite, the actions menu) or in
/// the list ("Archived Apps ›" as the last row); the Google Play list has no
/// "+" in the navigation bar (apps are added from its empty/error states). These screens are pushed, so
/// the tab bar is hidden on them (`StackPushedScreen.swift`); no button may
/// sit in the bottom strip where it was. Runs on fake data with the Google
/// Play account seeded.
final class AppListBottomToolbarUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testAppStoreAppListShowsArchivedAppsAsTheLastRow() {
        app = .launchedOnFakeDataWithGooglePlay()
        app.openAccount("Northwind Labs, API Key · Admin")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch.waitForExistence(timeout: 15),
                      "The App Store app list")

        app.assertNoBottomToolbar()
        let archived = app.revealArchivedAppsRow()
        archived.tap()
        XCTAssertTrue(app.navigationBars["Archived Apps"].waitForExistence(timeout: 10), "The row opens Archived Apps")
    }

    func testGooglePlayAppListHasNoAddInTheNavigationBarAndArchivedAppsAsTheLastRow() {
        app = .launchedOnFakeDataWithGooglePlay()
        app.openAccount("Northwind Labs, Service Account Key")

        let gear = app.navigationBars.buttons["Manage Account"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 15), "The gear is in the navigation bar")
        XCTAssertTrue(gear.isHittable)
        XCTAssertFalse(app.navigationBars.buttons["googlePlayAppList.addApp"].exists,
                       "\"Add App\" is no longer a + in the navigation bar")

        app.assertNoBottomToolbar()
        let archived = app.revealArchivedAppsRow()
        archived.tap()
        XCTAssertTrue(app.navigationBars["Archived Apps"].waitForExistence(timeout: 10), "The row opens Archived Apps")
    }

    /// Regression: the empty state no longer offers "Add App" (apps are
    /// added from the error state's "Add Manually" only); "Archived Apps"
    /// stays. Reached by archiving every fake Play app.
    func testGooglePlayAppListEmptyStateHasNoAddButton() {
        app = .launchedOnFakeDataWithGooglePlay()
        app.openAccount("Northwind Labs, Service Account Key")
        XCTAssertTrue(app.navigationBars.buttons["Manage Account"].firstMatch.waitForExistence(timeout: 15))

        for name in ["Trailhead", "Ledger Pocket", "Mosaic Notes", "Harbor Transit"] {
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15), "The \"\(name)\" row")
            row.swipeLeft()
            let archive = app.buttons["Archive"].firstMatch
            XCTAssertTrue(archive.waitForExistence(timeout: 10), "Archive swipe action for \"\(name)\"")
            archive.tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 10), "\"\(name)\" is archived")
        }

        XCTAssertTrue(app.staticTexts["No Apps"].waitForExistence(timeout: 10), "The empty state")
        XCTAssertTrue(app.staticTexts["No apps found for this account."].exists)
        XCTAssertFalse(app.buttons["Add App"].exists, "No \"Add App\" in the empty state")
        XCTAssertFalse(app.navigationBars.buttons["googlePlayAppList.addApp"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Archived Apps")).firstMatch.exists,
                      "\"Archived Apps\" stays in the empty state")
    }

    func testAppDetailShowsFavoriteAndArchiveInTheNavigationBar() {
        app = .launchedOnFakeDataWithGooglePlay()
        app.openAccount("Northwind Labs, API Key · Admin")
        let trailhead = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15))
        trailhead.tap()

        let favorite = app.navigationBars.buttons["appDetail.favorite"].firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: 15), "The favorite star is in the navigation bar")
        XCTAssertTrue(favorite.isHittable)
        let toggled = favorite.label == "Favorite" ? "Unfavorite" : "Favorite"
        favorite.tap()
        let toggledStar = app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "appDetail.favorite", toggled)
        ).firstMatch
        XCTAssertTrue(toggledStar.waitForExistence(timeout: 10), "Tapping the star toggles the favorite")

        let actions = app.navigationBars.buttons["appDetail.actions"].firstMatch
        XCTAssertTrue(actions.exists, "The actions menu is in the navigation bar")
        XCTAssertTrue(actions.isHittable)
        app.assertNoBottomToolbar()

        actions.tap()
        XCTAssertTrue(app.buttons["Archive"].waitForExistence(timeout: 10), "Archive is in the actions menu")
    }
}

private extension XCUIApplication {

    /// A freshly seeded fake store with the Google Play account, in English,
    /// without the connection guide.
    static func launchedOnFakeDataWithGooglePlay() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.googlePlayAccounts", "YES",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    /// Home › Accounts › the account row labelled exactly `label`.
    func openAccount(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let accounts = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row", file: file, line: line)
        accounts.tap()
        let row = buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The \"\(label)\" account", file: file, line: line)
        row.tap()
    }

    /// The tab bar is hidden on these pushed screens, and no button (outside
    /// the list rows, which scroll under it) sits in the bottom strip where
    /// the tab bar was.
    func assertNoBottomToolbar(file: StaticString = #filePath, line: UInt = #line) {
        let appsTab = tabBars.buttons["Apps"].firstMatch
        let hidden = NSPredicate { _, _ in !appsTab.exists || !appsTab.isHittable }
        let expectation = XCTNSPredicateExpectation(predicate: hidden, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed,
                       "The tab bar is hidden on a pushed screen", file: file, line: line)
        // A `.bottomBar` item isn't exposed as a toolbar on iOS 26: look for
        // any button drawn in the bottom strip.
        let window = windows.firstMatch.frame
        let bottomStrip = CGRect(x: window.minX, y: window.maxY - Self.bottomStripHeight,
                                 width: window.width, height: Self.bottomStripHeight)
        guard let snapshot = try? self.snapshot() else {
            return XCTFail("No accessibility snapshot", file: file, line: line)
        }
        let overlapping = Self.buttons(in: snapshot, overlapping: bottomStrip)
        XCTAssertTrue(overlapping.isEmpty, "Buttons drawn in the bottom strip: \(overlapping)", file: file, line: line)
    }

    /// The height of the compact tab bar plus the home indicator.
    static let bottomStripHeight: CGFloat = 83

    /// Labels of the buttons that overlap `frame`, skipping the tab bar
    /// itself and list cells.
    static func buttons(in element: XCUIElementSnapshot, overlapping frame: CGRect) -> [String] {
        switch element.elementType {
        case .tabBar, .cell:
            return []
        case .button where element.frame.intersects(frame) && !element.frame.isEmpty:
            return [element.label]
        default:
            return element.children.flatMap { buttons(in: $0, overlapping: frame) }
        }
    }

    /// The "Archived Apps" row, scrolled into view above the bottom strip.
    func revealArchivedAppsRow(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = buttons["appList.archivedApps"].firstMatch
        let bottomLimit = windows.firstMatch.frame.maxY - Self.bottomStripHeight
        var swipes = 0
        while !(row.exists && row.isHittable && row.frame.maxY <= bottomLimit) && swipes < 8 {
            swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The Archived Apps row", file: file, line: line)
        XCTAssertTrue(row.isHittable, "The Archived Apps row can be tapped", file: file, line: line)
        XCTAssertLessThanOrEqual(row.frame.maxY, bottomLimit, "The row scrolls clear of the bottom strip", file: file, line: line)
        XCTAssertTrue(row.label.contains("Archived Apps"), file: file, line: line)
        return row
    }
}
