import XCTest
@testable import StackConnect

/// Settings › Backup › Import backup and incoming `.scbackup` files: both
/// open the same flow, only with the `fullBackup` flag.
@MainActor
final class BackupImportPresenterTests: XCTestCase {

    private let url = URL(fileURLWithPath: "/tmp/StackConnect-2026-12-20.scbackup")

    func testTheSettingsRowOpensTheFlowWithTheFlagOn() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: true]))

        HomeCoordinator().navigateToBackupImport(presenter: presenter)

        XCTAssertEqual(presenter.request?.source, .settings)
        XCTAssertNil(presenter.request?.fileURL)
    }

    func testNothingOpensWithTheFlagOff() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: false]))

        presenter.present(source: .settings)

        XCTAssertNil(presenter.request)
    }

    func testAnIncomingFileWaitsForTheUnlockThenOpens() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: true]))

        presenter.receive(url)
        XCTAssertEqual(presenter.pendingIncoming, url)
        XCTAssertNil(presenter.request, "held until the app is unlocked")

        presenter.openPendingIncoming()
        XCTAssertNil(presenter.pendingIncoming)
        XCTAssertEqual(presenter.request?.source, .openFile)
        XCTAssertEqual(presenter.request?.fileURL, url)
    }

    func testAnIncomingFileWithTheFlagOffSaysNotAvailable() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: false]))

        presenter.receive(url)

        XCTAssertTrue(presenter.showsUnavailable)
        XCTAssertNil(presenter.pendingIncoming)
        XCTAssertNil(presenter.request)
    }

    func testTheOnboardingHostsTheFlowWhileExpectedOrOnScreen() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: true]))
        XCTAssertFalse(presenter.hostsInOnboarding)

        presenter.isOnboardingExpected = true
        presenter.receive(url)
        presenter.openPendingIncoming()
        XCTAssertTrue(presenter.hostsInOnboarding, "an incoming file at launch waits for the onboarding")
        XCTAssertEqual(presenter.request?.source, .openFile)

        presenter.onboardingDidAppear()
        XCTAssertTrue(presenter.isOnboardingOnScreen)
        XCTAssertFalse(presenter.isOnboardingExpected)

        presenter.onboardingDidEnd()
        XCTAssertFalse(presenter.hostsInOnboarding)
    }

    func testTheSameFileDeliveredTwiceOpensOnce() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: true]))
        presenter.receive(url)
        presenter.openPendingIncoming()
        let first = presenter.request

        presenter.receive(url)

        XCTAssertNil(presenter.pendingIncoming, "the root and the onboarding both deliver it")
        XCTAssertEqual(presenter.request, first)
    }

    func testTheLastImportIsReadOnce() {
        let presenter = BackupImportPresenter(featureFlags: .testing([.fullBackup: true]))
        var report = BackupImportReport()
        report.turnedOnAppLock = true
        presenter.didImport(report)

        XCTAssertEqual(presenter.takeLastImport(), report)
        XCTAssertNil(presenter.takeLastImport())
    }

    func testOnlyBackupFilesAreRecognized() {
        XCTAssertTrue(BackupFileType.isBackup(url))
        XCTAssertFalse(BackupFileType.isBackup(URL(fileURLWithPath: "/tmp/export-1.scexport")))
        XCTAssertFalse(BackupFileType.isBackup(URL(string: "stackconnect://home")!))
    }

    func testTheFakeScenarioArgumentIsParsed() {
        XCTAssertEqual(FakeBackupScenario(arguments: ["-StackFakeBackupScenario", "newerSchema"]), .newerSchema)
        XCTAssertEqual(FakeBackupScenario(arguments: ["-StackFakeBackupScenario", "WRITEFAILURE"]), .writeFailure)
        XCTAssertNil(FakeBackupScenario(arguments: ["-StackFakeBackupScenario", "nope"]))
        XCTAssertNil(FakeBackupScenario(arguments: []))
    }
}
