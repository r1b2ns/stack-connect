import UIKit
import XCTest
@testable import StackConnect

/// Work a screen starts on appearance waits while the app is in the
/// background (a silent push cold launch builds the scene there).
@MainActor
final class ForegroundWorkGateTests: XCTestCase {

    private var center: NotificationCenter!
    private var isInBackground = false

    override func setUp() async throws {
        try await super.setUp()
        center = NotificationCenter()
        isInBackground = false
    }

    override func tearDown() async throws {
        center = nil
        try await super.tearDown()
    }

    private func makeSUT() -> ForegroundWorkGate {
        ForegroundWorkGate(isInBackground: { [unowned self] in self.isInBackground }, notificationCenter: center)
    }

    private func becomeActive() {
        isInBackground = false
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    func testInTheForegroundTheWorkRunsNow() {
        let sut = makeSUT()
        var runs = 0

        let ranNow = sut.runInForeground("test") { runs += 1 }

        XCTAssertTrue(ranNow)
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(sut.hasPendingWork)
    }

    func testInTheBackgroundTheWorkWaitsAndRunsOnceWhenActive() {
        isInBackground = true
        let sut = makeSUT()
        var runs = 0

        let ranNow = sut.runInForeground("test") { runs += 1 }
        XCTAssertFalse(ranNow)
        XCTAssertEqual(runs, 0)
        XCTAssertTrue(sut.hasPendingWork)

        becomeActive()
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(sut.hasPendingWork)

        becomeActive()
        XCTAssertEqual(runs, 1, "Becoming active again doesn't run it again")
    }

    func testRepeatedCallsInTheBackgroundRunOnce() {
        isInBackground = true
        let sut = makeSUT()
        var runs = 0

        sut.runInForeground("test") { runs += 1 }
        sut.runInForeground("test") { runs += 1 }
        becomeActive()

        XCTAssertEqual(runs, 1)
    }

    func testAfterBecomingActiveNewWorkRunsNow() {
        isInBackground = true
        let sut = makeSUT()
        var runs = 0
        sut.runInForeground("test") { runs += 1 }
        becomeActive()

        sut.runInForeground("test") { runs += 1 }

        XCTAssertEqual(runs, 2)
    }
}
