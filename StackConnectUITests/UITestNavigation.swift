import XCTest

/// Shared navigation from the first tab's root. The first tab is Now (the
/// widget board); the accounts list (`HomeRoute.accountsList`, the same
/// screen as Settings › Accounts) is one push away, behind Now's "All apps and
/// accounts" row (`TodayAllAppsRow`, identifier `today.allApps`).
extension XCUIApplication {

    /// The first tab's label in English (Now, formerly Apps / Today).
    static let firstTabLabel = "Now"

    /// Now's "All apps and accounts" row. It shows once Now has loaded,
    /// language independent.
    var nowAllAppsRow: XCUIElement {
        descendants(matching: .any).matching(identifier: "today.allApps").firstMatch
    }

    /// Now's "Connect an Account" button when no account is connected
    /// (`TodayNoAccountsCard`): opens the account wizard's Type step.
    var nowConnectAccountButton: XCUIElement {
        buttons["today.empty.connect"].firstMatch
    }

    /// Now › All apps and accounts: pushes the accounts list.
    func openAccountsList(timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        let row = nowAllAppsRow
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "All apps and accounts on Now", file: file, line: line)
        row.tap()
    }
}
