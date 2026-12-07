import XCTest

/// Shared launch and navigation of the account wizard UI tests.
extension XCUIApplication {

    /// Launches the app on an empty fake store (`-StackFakeData YES
    /// -StackFakeDataEmpty YES`: no account, no network, no Keychain), in
    /// English, without "Sign in with Google" and, unless `connectionGuide`,
    /// without the connection guide (its sheet over the Credentials step, the
    /// trust panel, How It Works). `appleIdSignIn` decides whether App Store
    /// Connect offers email and password on the Method step. `googlePlay`
    /// shows Google Play (flag `googlePlayAccounts`); `googleSignIn` and
    /// `googlePlaySignIn` decide whether "Sign in with Google" is offered
    /// (Google Play needs both).
    static func launchedOnEmptyStore(
        appleIdSignIn: Bool = false,
        connectionGuide: Bool = false,
        googlePlay: Bool = false,
        googleSignIn: Bool = false,
        googlePlaySignIn: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataEmpty", "YES",
            "-featureFlag.appleIdSignIn", appleIdSignIn ? "YES" : "NO",
            "-featureFlag.googleSignIn", googleSignIn ? "YES" : "NO",
            "-featureFlag.googlePlaySignIn", googlePlaySignIn ? "YES" : "NO",
            "-featureFlag.accountConnectionGuide", connectionGuide ? "YES" : "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        if googlePlay {
            app.launchArguments += ["-featureFlag.googlePlayAccounts", "YES"]
        }
        app.launch()
        return app
    }

    /// Empty Home › the Type step › the `kind` row (`apple`, `firebase`,
    /// `googlePlay`, `importFile`). The Type step opens from "Add Account"
    /// (flag `appleIdSignIn` OFF) or "Firebase and Other Accounts" (ON).
    func openAddAccountWizard(choosing kind: String, file: StaticString = #filePath, line: UInt = #line) {
        let addAccount = firstAccountButton("addAccount")
        let otherAccount = firstAccountButton("otherAccount")
        let shown = NSPredicate { _, _ in addAccount.exists || otherAccount.exists }
        let expectation = XCTNSPredicateExpectation(predicate: shown, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 20), .completed,
                       "The empty Home's call to action", file: file, line: line)
        (addAccount.exists ? addAccount : otherAccount).tap()

        let row = buttons["accountWizard.kind.\(kind)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The \(kind) row of the wizard's Type step", file: file, line: line)
        row.tap()
    }

    /// A button of the empty Home's call to action (`FirstAccountAction.rawValue`).
    func firstAccountButton(_ action: String) -> XCUIElement {
        buttons["firstAccount.\(action)"].firstMatch
    }

    /// The card of `method` (`AccountWizardMethod.rawValue`) on the Method step.
    func methodCard(_ method: String) -> XCUIElement {
        buttons["accountWizard.method.\(method)"].firstMatch
    }
}
