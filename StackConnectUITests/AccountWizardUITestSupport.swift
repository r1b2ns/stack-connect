import XCTest

/// Shared launch and navigation of the account wizard UI tests.
extension XCUIApplication {

    /// Launches the app on an empty fake store (`-StackFakeData YES
    /// -StackFakeDataEmpty YES`: no account, no network, no Keychain), in
    /// English, without "Sign in with Google" and without the connection
    /// guide sheet over the Credentials step. `appleIdSignIn` decides whether
    /// App Store Connect offers email and password on the Method step.
    static func launchedOnEmptyStore(appleIdSignIn: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataEmpty", "YES",
            "-featureFlag.appleIdSignIn", appleIdSignIn ? "YES" : "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    /// Empty Home › Add Account › the `kind` row of the Type step
    /// (`apple`, `firebase`, `googlePlay`, `importFile`).
    func openAddAccountWizard(choosing kind: String, file: StaticString = #filePath, line: UInt = #line) {
        let addAccount = buttons["Add Account"].firstMatch
        XCTAssertTrue(addAccount.waitForExistence(timeout: 20), "The empty Home's Add Account button", file: file, line: line)
        addAccount.tap()

        let row = buttons["accountWizard.kind.\(kind)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The \(kind) row of the wizard's Type step", file: file, line: line)
        row.tap()
    }

    /// The card of `method` (`AccountWizardMethod.rawValue`) on the Method step.
    func methodCard(_ method: String) -> XCUIElement {
        buttons["accountWizard.method.\(method)"].firstMatch
    }
}
