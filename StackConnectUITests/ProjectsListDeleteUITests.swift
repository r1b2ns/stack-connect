import XCTest

/// Regression: Projects list › swipe a project › trash › "Delete Project"
/// closed the alert without deleting. SwiftUI resets the alert's binding
/// (which cleared the pending row) before the button's action ran, and the
/// action then found nothing to delete. Runs on fake data with flag
/// `projects` ON, where "Trailhead" is the only project.
final class ProjectsListDeleteUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testSwipeDeleteAndConfirmRemovesTheProject() {
        app = .launchedOnFakeDataWithProjects()
        app.openProjectsList()

        let trailhead = app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15), "The Trailhead row of the projects list")

        trailhead.swipeLeft()
        let trash = app.buttons["projects.delete"].firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 5), "The row's trash swipe action")
        trash.tap()

        let confirm = app.buttons["projects.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "The alert's Delete Project button")
        confirm.tap()

        XCTAssertTrue(trailhead.waitForNonExistence(timeout: 10), "Trailhead must be deleted after Delete Project")
        XCTAssertTrue(app.staticTexts["No Projects Yet"].waitForExistence(timeout: 10),
                      "The empty state shows once the only project is deleted")
    }
}

/// With flag `projects` ON the Accounts card moves from the Home to the top
/// of the projects list: the Home shows the Projects card only, and the
/// projects list's first row opens the unified accounts list.
final class ProjectsListAccountsCardUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTheAccountsCardMovesFromTheHomeToTheProjectsList() {
        app = .launchedOnFakeDataWithProjects()
        XCTAssertTrue(app.buttons["home.projects"].firstMatch.waitForExistence(timeout: 20), "The Projects card of Home")
        XCTAssertFalse(app.buttons["home.accounts"].exists, "No Accounts card on the Home with flag projects ON")

        app.openProjectsList()

        let accounts = app.buttons["projects.accounts"].firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 15), "The Accounts card of the projects list")
        let trailhead = app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15), "The Trailhead row")
        XCTAssertLessThan(accounts.frame.minY, trailhead.frame.minY, "The Accounts card sits above the projects")

        accounts.tap()
        XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 10), "The unified accounts list")

        // The back button (the first of the bar).
        app.navigationBars["Accounts"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(accounts.waitForExistence(timeout: 10), "Back on the projects list, the card is still there")
    }
}

/// "Link Items" › "Add Account" (under the search field) opens the account
/// wizard over the picker, and closing it keeps the picker's unsaved
/// selection. Adding a real account needs real credentials, so the
/// new-account reload is covered by the view model tests.
final class ProjectItemPickerAddAccountUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testAddAccountOpensTheWizardAndKeepsTheSelection() {
        app = .launchedOnFakeDataWithProjects()
        app.openProjectsList()

        let trailhead = app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15), "The Trailhead row")
        trailhead.tap()

        let menu = app.buttons["project.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "The project screen's menu")
        menu.tap()
        let edit = app.buttons["project.edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "Edit Project")
        edit.tap()
        let linkItems = app.buttons["projectEditor.linkItems"].firstMatch
        XCTAssertTrue(linkItems.waitForExistence(timeout: 10), "The editor's Link Items")
        linkItems.tap()

        let addAccount = app.buttons["projectPicker.addAccount"].firstMatch
        XCTAssertTrue(addAccount.waitForExistence(timeout: 15), "The picker's Add Account row")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.exists, "The picker's search field")
        XCTAssertLessThan(search.frame.minY, addAccount.frame.minY, "Add Account sits under the search field")

        // An unsaved change: the first item toggled.
        let item = app.buttons.matching(identifier: "projectPicker.item").firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "A picker item")
        let wasSelected = item.isSelected
        item.tap()
        XCTAssertNotEqual(item.isSelected, wasSelected)

        addAccount.tap()
        let appStoreKind = app.buttons["accountWizard.kind.apple"].firstMatch
        XCTAssertTrue(appStoreKind.waitForExistence(timeout: 10), "The account wizard's Type step")

        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(addAccount.waitForExistence(timeout: 10), "Back on the picker")
        XCTAssertNotEqual(item.isSelected, wasSelected, "The unsaved selection survives the wizard")
    }
}

extension XCUIApplication {

    /// A freshly seeded fake store with flag `projects` ON, in English,
    /// without the connection guide. `extraArguments` go after the defaults
    /// (e.g. `-StackFakeProjectsIntro YES`, `ProjectsIntroUITests`).
    static func launchedOnFakeDataWithProjects(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.projects", "YES",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ] + extraArguments
        app.launchForUITests()
        return app
    }

    /// Home › Projects.
    func openProjectsList(file: StaticString = #filePath, line: UInt = #line) {
        let projects = buttons["home.projects"].firstMatch
        if !projects.waitForExistence(timeout: 20) {
            let homeTab = tabBars.buttons["Home"].firstMatch
            if homeTab.exists { homeTab.tap() }
        }
        XCTAssertTrue(projects.waitForExistence(timeout: 15), "The Projects card of Home", file: file, line: line)
        projects.tap()
    }
}
