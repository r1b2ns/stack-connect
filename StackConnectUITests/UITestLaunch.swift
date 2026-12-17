import XCTest

/// The one way UI tests launch the app: every launch helper sets its own
/// `launchArguments`, then calls `launchForUITests()`, which appends the
/// arguments shared by every UI test run.
extension XCUIApplication {

    /// `-UITestsDisableAnimations YES` (DEBUG only, `UITestAnimations` in the
    /// app): no push, sheet or fade to wait for.
    static let sharedUITestArguments = ["-UITestsDisableAnimations", "YES"]

    /// Appends `sharedUITestArguments` unless the key is already there (a test
    /// that needs animations passes `-UITestsDisableAnimations NO` itself). Call it after
    /// reassigning `launchArguments` before a relaunch that is not
    /// `launchForUITests()` (e.g. `open(_:)` on a terminated app).
    func addSharedUITestArguments() {
        guard !launchArguments.contains(Self.sharedUITestArguments[0]) else { return }
        launchArguments += Self.sharedUITestArguments
    }

    /// `launch()` with the shared UI test arguments.
    func launchForUITests() {
        addSharedUITestArguments()
        launch()
    }
}
