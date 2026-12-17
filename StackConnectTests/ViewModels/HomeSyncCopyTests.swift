import XCTest
@testable import StackConnect

/// The Home sync card's copy: title and VoiceOver progress value.
final class HomeSyncCopyTests: XCTestCase {

    func testTitleBeforeTheAccountsAreLoaded() {
        let state = SyncState(isSyncing: true)
        XCTAssertEqual(HomeSyncCopy.title(for: state), String(localized: "Syncing…"))
        XCTAssertNil(HomeSyncCopy.progressValue(for: state))
    }

    func testTitleCountsEveryAccountOfTheRunNotOnlyThoseStillRunning() {
        var state = SyncState(isSyncing: true)
        state.runAccountCount = 6
        state.runCompletedAccountCount = 4
        state.accountsInProgress = ["a", "b"]
        XCTAssertEqual(HomeSyncCopy.title(for: state), String(localized: "Syncing \(6) account(s)…"))
    }

    func testProgressValueIsDoneOfTotal() {
        var state = SyncState(isSyncing: true)
        state.runAccountCount = 6
        state.runCompletedAccountCount = 2
        XCTAssertEqual(HomeSyncCopy.progressValue(for: state), String(localized: "\(2) of \(6)"))
        state.runCompletedAccountCount = 9
        XCTAssertEqual(HomeSyncCopy.progressValue(for: state), String(localized: "\(6) of \(6)"), "Never past the total")
    }
}
