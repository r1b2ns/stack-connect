import XCTest

/// Regression: inside a sheet, activating the `stackSearchable` field used to
/// replace the navigation bar on iOS 26, so Cancel/Invite (Save, Done, +…)
/// could not be tapped until the search was closed. The Select Testers sheet
/// of an internal TestFlight group stands for every searchable sheet: they all
/// share the same modifier.
final class SheetSearchToolbarUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testSelectTestersKeepsCancelAndInviteTappableWhileSearching() {
        app = .launchedOnFakeData()
        app.openSelectTestersSheet()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "The sheet's search field")
        search.tap()
        search.typeText("admin")

        XCTAssertEqual(search.value as? String, "admin", "The query keeps its lowercase first letter")

        let cancel = app.navigationBars["Select Testers"].buttons["Cancel"]
        let invite = app.navigationBars["Select Testers"].buttons["Invite"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "Cancel stays in the navigation bar while searching")
        XCTAssertTrue(invite.exists, "Invite stays in the navigation bar while searching")
        XCTAssertTrue(cancel.isHittable, "Cancel is tappable while searching")
        XCTAssertTrue(invite.isHittable, "Invite is tappable while searching")

        // Pick a matching tester, then Invite must be enabled and tappable
        // without closing the search first.
        let tester = app.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", "Avery Chen")).firstMatch
        XCTAssertTrue(tester.waitForExistence(timeout: 5), "A tester matching \"admin\"")
        tester.tap()
        XCTAssertTrue(invite.isEnabled, "Invite is enabled once a tester is selected")
        XCTAssertTrue(invite.isHittable, "Invite is still tappable with the search active")
    }

    /// Regression: the tester rows were drawn in the accent tint (blue title,
    /// light blue email, faint blue roles). The fix (`stackDataRow`) must keep
    /// each row a tappable button that VoiceOver reports as selected.
    /// The colour itself is pinned by `StackDataRowModifierTests`.
    func testSelectTestersRowIsASelectableButton() {
        app = .launchedOnFakeData()
        app.openSelectTestersSheet()

        let tester = app.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", "Avery Chen")).firstMatch
        XCTAssertTrue(tester.waitForExistence(timeout: 10), "The tester row is exposed as a button")
        XCTAssertFalse(tester.isSelected, "Nobody is selected when the sheet opens")

        tester.tap()
        XCTAssertTrue(tester.isSelected, "Tapping the row selects the tester (VoiceOver: Selected)")
        XCTAssertTrue(app.navigationBars["Select Testers"].buttons["Invite"].isEnabled, "Invite is enabled once a tester is selected")

        tester.tap()
        XCTAssertFalse(tester.isSelected, "Tapping again deselects the tester")
    }
}

private extension XCUIApplication {

    /// Launches the app on a freshly seeded fake store (`-StackFakeData YES
    /// -StackFakeDataReset YES`), in English, without the connection guide.
    static func launchedOnFakeData() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        return app
    }

    /// Home › Accounts › Northwind Labs (App Store Connect) › Trailhead ›
    /// TestFlight › Northwind QA › Testers › Add Tester.
    func openSelectTestersSheet(file: StaticString = #filePath, line: UInt = #line) {
        tapElement(labelled: "Accounts", in: buttons, beginsWith: true, file: file, line: line)
        tapElement(labelled: "Northwind Labs", in: buttons, file: file, line: line)
        tapElement(labelled: "Trailhead", in: buttons, file: file, line: line)
        tapElement(labelled: "TestFlight", in: buttons, scrolling: true, file: file, line: line)
        tapElement(labelled: "Northwind QA", in: buttons, file: file, line: line)
        tapElement(labelled: "Testers", in: buttons, file: file, line: line)

        let add = navigationBars.buttons["Add Tester"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The Testers screen's Add Tester button", file: file, line: line)
        add.tap()

        XCTAssertTrue(navigationBars["Select Testers"].waitForExistence(timeout: 10), "The Select Testers sheet", file: file, line: line)
    }

    /// Taps the first element of `query` whose label contains (or begins
    /// with) `label`, swiping up to find it when `scrolling`.
    private func tapElement(
        labelled label: String,
        in query: XCUIElementQuery,
        beginsWith: Bool = false,
        scrolling: Bool = false,
        file: StaticString,
        line: UInt
    ) {
        let format = beginsWith ? "label BEGINSWITH %@" : "label CONTAINS %@"
        let element = query.matching(NSPredicate(format: format, label)).firstMatch
        if scrolling {
            var swipes = 0
            while !(element.exists && element.isHittable) && swipes < 6 {
                swipeUp()
                swipes += 1
            }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 15), "The \"\(label)\" row", file: file, line: line)
        element.tap()
    }
}
