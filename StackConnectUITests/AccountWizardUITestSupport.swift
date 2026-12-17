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
        app.launchForUITests()
        return app
    }

    /// Empty Now › "Connect an Account" › the Type step › the `kind` row
    /// (`apple`, `firebase`, `googlePlay`, `importFile`). Same card whatever
    /// the `appleIdSignIn` flag.
    func openAddAccountWizard(choosing kind: String, file: StaticString = #filePath, line: UInt = #line) {
        let connect = nowConnectAccountButton
        XCTAssertTrue(connect.waitForExistence(timeout: 20), "The empty Now's call to action", file: file, line: line)
        connect.tap()

        XCTAssertTrue(buttons["accountWizard.kind.apple"].firstMatch.waitForExistence(timeout: 10), "The Type step",
                      file: file, line: line)
        // The rows below the stores (code hosts, import) may need a scroll.
        let row = buttons["accountWizard.kind.\(kind)"].firstMatch
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 4 {
            swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The \(kind) row of the wizard's Type step", file: file, line: line)
        row.tap()
    }

    /// The accounts list's first-account card "Connect an Account" button
    /// (`FirstAccountPrompt.buttonIdentifier`; Now's own empty card is
    /// `nowConnectAccountButton`).
    func firstAccountButton() -> XCUIElement {
        buttons["firstAccount.addAccount"].firstMatch
    }

    /// The card of `method` (`AccountWizardMethod.rawValue`) on the Method step.
    func methodCard(_ method: String) -> XCUIElement {
        buttons["accountWizard.method.\(method)"].firstMatch
    }
}
