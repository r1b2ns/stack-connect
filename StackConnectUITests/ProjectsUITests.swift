import XCTest

/// Projects (flag `projects`, plan `projects.md` §10) on fake data: the tab
/// follows the flag; a project linking several App Store apps of one account
/// is created, shows its default dashboard, is customized, loses a link and
/// is deleted; a project started from an app gets its suggestions.
final class ProjectsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag

    func testTheProjectsTabIsAbsentWithTheFlagOff() {
        app = launch(projects: false)

        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 30), "The tab bar")
        XCTAssertTrue(app.tabBars.buttons["Settings"].exists)
        XCTAssertFalse(app.tabBars.buttons["Projects"].exists, "No Projects tab with the flag OFF")
    }

    func testTheProjectsTabIsPresentWithTheFlagOn() {
        app = launch(projects: true)

        let tab = app.tabBars.buttons["Projects"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Projects tab")
        tab.tap()

        XCTAssertTrue(app.navigationBars["Projects"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("projects.empty").waitForExistence(timeout: 10), "No project yet")
    }

    func testTheProjectsTabComesRightAfterAppsBeforeTheAuthenticator() {
        app = launch(projects: true, authenticator: true)

        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 30), "The tab bar")
        let order = ["Apps", "Projects", "Authenticator", "Settings"]
        let minXs = order.map { title -> CGFloat in
            let button = app.tabBars.buttons[title]
            XCTAssertTrue(button.exists, "The \(title) tab")
            return button.frame.minX
        }
        XCTAssertEqual(minXs, minXs.sorted(), "Tab bar order: \(order.joined(separator: ", "))")
        XCTAssertEqual(Set(minXs).count, order.count, "Four distinct tabs")
    }

    // MARK: - Lifecycle

    func testCreateCustomizeUnlinkAndDeleteAProject() {
        app = launch(projects: true)
        waitForTheAppStoreAppsToBeStored()

        // Create: two App Store apps of the Northwind account.
        app.tabBars.buttons["Projects"].tap()
        let create = app.buttons["projects.create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "The + button")
        create.tap()

        let name = app.textFields["project.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "The identity step")
        let empty = app.buttons["projectWizard.start.empty"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "The Start from choice")
        empty.tap()
        name.tap()
        name.typeText("Northwind Apps")
        tapPrimaryButton()

        for bundleId in ["com.northwind.trailhead", "com.northwind.ledger"] {
            tapCandidate(bundleId)
        }
        tapPrimaryButton()
        XCTAssertTrue(app.staticTexts["2 items linked"].waitForExistence(timeout: 10), "The review step counts items")
        tapPrimaryButton()

        // The new project's home, with its default dashboard.
        XCTAssertTrue(element("projectHome.header").waitForExistence(timeout: 15), "The project home opens")
        XCTAssertTrue(element("projectHome.segment").exists, "Dashboard / Releases")
        for kind in ["inReview", "awaitingRelease", "recentReviews"] {
            XCTAssertTrue(element("projectHome.widget.\(kind)").waitForExistence(timeout: 10), "The \(kind) widget")
        }
        XCTAssertFalse(element("projectHome.widget.firebaseStability").exists, "No Firebase link, no Stability")
        if UIDevice.current.userInterfaceIdiom == .phone {
            // Regression: on compact width the two compact widgets shared a
            // row at half width. Each now takes the full width, one per row.
            let inReview = element("projectHome.widget.inReview").frame
            let awaitingRelease = element("projectHome.widget.awaitingRelease").frame
            XCTAssertLessThanOrEqual(inReview.maxY, awaitingRelease.minY, "In Review sits above Awaiting Release, not beside it")
            XCTAssertEqual(inReview.width, awaitingRelease.width, accuracy: 1, "Both full width")
            XCTAssertGreaterThan(inReview.width, app.frame.width * 0.8, "Full width: \(inReview.width) of \(app.frame.width)")
        }

        // It is in the list.
        goBack()
        let card = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "projects.card", "Northwind Apps")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "The project's card")
        XCTAssertTrue(card.label.contains("2 items linked"), "The card counts items: \(card.label)")
        card.tap()
        XCTAssertTrue(element("projectHome.widget.recentReviews").waitForExistence(timeout: 15), "Back on the project home")

        // Customize: remove Recent Reviews, then add it back.
        app.buttons["projectHome.edit"].firstMatch.tap()
        let activeReviews = element("customizeWidgets.active.recentReviews")
        XCTAssertTrue(activeReviews.waitForExistence(timeout: 10), "Customize Widgets lists the dashboard")
        XCTAssertFalse(element("customizeWidgets.add.firebaseStability").exists, "The gallery hides what the project can't feed")
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertFalse(element("customizeWidgets.size").exists, "Compact width: every widget is full width, no Small / Large menu")
        }
        activeReviews.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "The Delete swipe action")
        delete.tap()
        XCTAssertTrue(activeReviews.waitForNonExistence(timeout: 10), "Removed from the dashboard")

        let addReviews = element("customizeWidgets.add.recentReviews")
        XCTAssertTrue(addReviews.waitForExistence(timeout: 10), "Back in the gallery")
        addReviews.tap()
        XCTAssertTrue(activeReviews.waitForExistence(timeout: 10), "Added back")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(element("projectHome.widget.recentReviews").waitForExistence(timeout: 10), "On the dashboard again")

        // Services: remove one of the two links.
        app.buttons["projectHome.services"].firstMatch.tap()
        let link = element("projectServices.link")
        XCTAssertTrue(link.waitForExistence(timeout: 15), "The project's services")
        XCTAssertTrue(app.staticTexts["2 items linked"].exists)
        link.swipeLeft()
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "The Remove swipe action")
        remove.tap()
        XCTAssertTrue(app.staticTexts["1 item linked"].waitForExistence(timeout: 10), "One link left")

        // Delete the project: back to an empty list.
        let deleteProject = app.buttons["projectServices.delete"].firstMatch
        for _ in 0..<4 where !deleteProject.isHittable {
            app.swipeUp()
        }
        deleteProject.tap()
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "Delete Project", "projectServices.delete"
        )).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "The confirmation")
        confirm.tap()

        XCTAssertTrue(element("projects.empty").waitForExistence(timeout: 15), "Back on the list, which is empty")
        XCTAssertFalse(card.exists, "The project is gone")
    }

    // MARK: - Suggestions

    /// Start from the Trailhead App Store app: the name is prefilled and the
    /// linking step suggests, checked, the Firebase project that registers
    /// its bundle ID (its apps loaded live).
    func testStartFromAnAppSuggestsItsFirebaseProject() {
        app = launch(projects: true)
        waitForTheAppStoreAppsToBeStored()

        app.tabBars.buttons["Projects"].tap()
        let create = app.buttons["projects.create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "The + button")
        create.tap()

        // Start from an app is the default: pick Trailhead.
        let origin = app.buttons["projectWizard.origin"].firstMatch
        XCTAssertTrue(origin.waitForExistence(timeout: 10), "The Choose an App row")
        origin.tap()
        let trailhead = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "projectWizard.originCandidate", "com.northwind.trailhead"
        )).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 10), "Trailhead in the store apps")
        trailhead.tap()

        let name = app.textFields["project.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Back on the identity step")
        let prefilled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Trailhead"), object: name)
        XCTAssertEqual(XCTWaiter().wait(for: [prefilled], timeout: 10), .completed, "The name is the app's: \(String(describing: name.value))")
        tapPrimaryButton()

        // The suggestions, on top of the linking step.
        let originRow = suggestion(containing: "The app you started from")
        XCTAssertTrue(originRow.waitForExistence(timeout: 15), "The Suggested section")
        XCTAssertTrue(originRow.isSelected, "The starting app is checked")
        let firebaseRow = suggestion(containing: "Bundle ID registered in this Firebase project")
        XCTAssertTrue(firebaseRow.waitForExistence(timeout: 30), "The Firebase project registering com.northwind.trailhead")
        XCTAssertTrue(firebaseRow.label.contains("trailhead-prod-4f2a1"), firebaseRow.label)
        XCTAssertTrue(firebaseRow.isSelected, "An exact match is checked")
        XCTAssertFalse(suggestion(containing: "trailhead-ios").exists, "GitHub flag OFF, no GitHub account: no repository")

        // Review and create: the project links the Firebase project.
        tapPrimaryButton()
        let firebaseItem = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "trailhead-prod-4f2a1")).firstMatch
        XCTAssertTrue(firebaseItem.waitForExistence(timeout: 10), "The review lists the Firebase project")
        tapPrimaryButton()

        XCTAssertTrue(element("projectHome.header").waitForExistence(timeout: 15), "The project home opens")
        XCTAssertTrue(element("projectHome.widget.firebaseStability").waitForExistence(timeout: 15), "Firebase linked: the Stability widget")
    }

    // MARK: - Code hosts

    /// GitHub flag ON in fake data: starting from Trailhead suggests the
    /// Northwind GitHub repository named like it (unchecked, the name only
    /// looks alike); checked and created, the project home shows the CI
    /// widget with that repository.
    func testStartFromAnAppSuggestsItsRepositoryAndShowsTheCIWidget() {
        app = launch(projects: true, github: true)
        waitForTheAppStoreAppsToBeStored()

        app.tabBars.buttons["Projects"].tap()
        let create = app.buttons["projects.create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "The + button")
        create.tap()

        let origin = app.buttons["projectWizard.origin"].firstMatch
        XCTAssertTrue(origin.waitForExistence(timeout: 10), "The Choose an App row")
        origin.tap()
        let trailhead = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "projectWizard.originCandidate", "com.northwind.trailhead"
        )).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 10), "Trailhead in the store apps")
        trailhead.tap()
        let name = app.textFields["project.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Back on the identity step")
        tapPrimaryButton()

        let repository = suggestion(containing: "trailhead-ios")
        XCTAssertTrue(repository.waitForExistence(timeout: 15), "The GitHub repository named like the app is suggested")
        XCTAssertTrue(repository.label.contains("Repository with a similar name"), repository.label)
        XCTAssertFalse(repository.isSelected, "A similar name starts unchecked")
        scrollIntoReach(repository)
        repository.tap()
        let checked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: repository)
        XCTAssertEqual(XCTWaiter().wait(for: [checked], timeout: 5), .completed, "The repository is checked")

        tapPrimaryButton()
        let reviewed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "trailhead-ios")).firstMatch
        XCTAssertTrue(reviewed.waitForExistence(timeout: 10), "The review lists the repository")
        tapPrimaryButton()

        XCTAssertTrue(element("projectHome.header").waitForExistence(timeout: 15), "The project home opens")
        let widget = element("projectHome.widget.codeCI")
        for _ in 0..<6 where !widget.exists {
            app.swipeUp()
        }
        XCTAssertTrue(widget.waitForExistence(timeout: 15), "A repository linked: the CI widget")
        XCTAssertTrue(element("codeCI.repository.northwind-labs/trailhead-ios").waitForExistence(timeout: 15),
                      "The CI widget lists the repository")
    }

    // MARK: - Releases

    /// A project linking the Trailhead App Store app: Releases lists the
    /// versions found (fake App Store Connect versions and builds) and a
    /// version's events.
    func testReleasesListTheEventsOfAVersion() {
        app = launch(projects: true)
        waitForTheAppStoreAppsToBeStored()

        app.tabBars.buttons["Projects"].tap()
        let create = app.buttons["projects.create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "The + button")
        create.tap()
        let name = app.textFields["project.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "The identity step")
        let empty = app.buttons["projectWizard.start.empty"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "The Start from choice")
        empty.tap()
        name.tap()
        name.typeText("Trailhead")
        tapPrimaryButton()
        tapCandidate("com.northwind.trailhead")
        tapPrimaryButton()
        tapPrimaryButton()
        XCTAssertTrue(element("projectHome.header").waitForExistence(timeout: 15), "The project home opens")

        let releases = app.buttons["Releases"].firstMatch
        XCTAssertTrue(releases.waitForExistence(timeout: 10), "The Releases segment")
        releases.tap()

        XCTAssertTrue(element("projectReleases.versions").waitForExistence(timeout: 30), "The version picker")
        let version = app.buttons["4.2.0"].firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 30), "Trailhead 4.2.0 is found")
        version.tap()

        XCTAssertTrue(element("projectReleases.timeline").waitForExistence(timeout: 10), "The version's timeline")
        let onSale = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "projectReleases.event", "Ready for Sale"
        )).firstMatch
        XCTAssertTrue(onSale.waitForExistence(timeout: 30), "4.2.0's App Store version is listed")
        XCTAssertGreaterThanOrEqual(app.descendants(matching: .any).matching(identifier: "projectReleases.event").count, 2,
                                    "The version and its build")
    }

    // MARK: - Helpers

    private func suggestion(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "projectWizard.suggestion", text
        )).firstMatch
    }

    private func launch(projects: Bool, github: Bool = false, authenticator: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.projects", projects ? "YES" : "NO",
            "-featureFlag.authenticator", authenticator ? "YES" : "NO",
            "-featureFlag.githubAccounts", github ? "YES" : "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    /// The wizard links what the sync stored: open the Northwind App Store
    /// account's app list until its apps show, then go back to the root.
    private func waitForTheAppStoreAppsToBeStored() {
        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home")
        accounts.tap()
        let account = app.buttons.matching(NSPredicate(format: "label == %@", "Northwind Labs, API Key · Admin")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The Northwind App Store account")
        account.tap()
        let trailhead = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 30), "The App Store app list")
        goBack()
        goBack()
        XCTAssertTrue(app.tabBars.buttons["Projects"].waitForExistence(timeout: 10), "Back on the Apps tab's root")
    }

    private func tapPrimaryButton(file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["projectWizard.primaryButton"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "The wizard's primary button", file: file, line: line)
        let enabled = NSPredicate { _, _ in button.isEnabled }
        let expectation = XCTNSPredicateExpectation(predicate: enabled, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 10), .completed, "The primary button is enabled", file: file, line: line)
        button.tap()
    }

    /// Taps a candidate of the linking step, scrolling the list until the
    /// row is on screen above the pinned primary button: a row below the
    /// fold exists in the hierarchy but sits under the bottom bar.
    private func tapCandidate(_ bundleId: String, file: StaticString = #filePath, line: UInt = #line) {
        let candidate = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "projectWizard.candidate", bundleId
        )).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 15), "The \(bundleId) candidate", file: file, line: line)
        let bar = app.buttons["projectWizard.primaryButton"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "The wizard's primary button", file: file, line: line)

        let isReachable = { candidate.isHittable && candidate.frame.maxY < bar.frame.minY - 8 }
        for _ in 0..<8 where !isReachable() {
            // A short drag, so a row just below the fold does not overshoot
            // under the progress header.
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        XCTAssertTrue(isReachable(), "The \(bundleId) candidate is on screen", file: file, line: line)
        candidate.tap()
    }

    /// Scrolls the linking step until `row` sits above the pinned primary
    /// button.
    private func scrollIntoReach(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.buttons["projectWizard.primaryButton"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "The wizard's primary button", file: file, line: line)
        let isReachable = { row.isHittable && row.frame.maxY < bar.frame.minY - 8 }
        for _ in 0..<8 where !isReachable() {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        XCTAssertTrue(isReachable(), "The row is on screen", file: file, line: line)
    }

    private func goBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "The back button", file: file, line: line)
        back.tap()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
