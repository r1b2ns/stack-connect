import XCTest
@testable import StackConnect

/// The backup progress screens' steps and bar (`BackupProgressUiState`,
/// `BackupExportStep`, `BackupImportStep`).
@MainActor
final class BackupProgressTests: XCTestCase {

    private func state(_ states: [StackStepState]) -> BackupProgressUiState {
        BackupProgressUiState(kind: .export, eyebrow: "", title: "", subtitle: "",
                              steps: states.enumerated().map { StackBlockingTaskStep(id: "\($0.offset)", title: "S\($0.offset)", state: $0.element) })
    }

    func testTheBarCountsFinishedStepsAndTheRunningOnesShare() {
        var progress = state([.done, .warning, .active, .pending])
        XCTAssertEqual(progress.progress, 0.5)
        XCTAssertEqual(progress.stepNumber, 3)
        XCTAssertEqual(progress.counterText, StackBlockingTaskCopy.stepCounter(3, of: 4))

        progress.activeFraction = 0.5
        XCTAssertEqual(progress.progress, 0.625)

        progress.update("2", state: .done)
        XCTAssertEqual(progress.stepNumber, 3, "the last finished one")
        XCTAssertEqual(progress.progress, 0.75)
    }

    func testStartingAStepResetsItsShare() {
        var progress = state([.active, .pending])
        progress.activeFraction = 0.9
        progress.update("0", state: .done)
        progress.update("1", state: .active)
        XCTAssertEqual(progress.activeFraction, 0)
        XCTAssertEqual(progress.activeStep?.id, "1")
    }

    func testTheRunningAccountIsKeptInView() {
        var progress = state([.active])
        progress.accounts = [BackupProgressAccount(id: "a", name: "A", provider: .apple, status: .imported),
                             BackupProgressAccount(id: "b", name: "B", provider: .github)]
        XCTAssertNil(progress.runningAccountId)
        progress.updateAccount("b", status: .importing)
        XCTAssertEqual(progress.runningAccountId, "b")
    }

    func testExportStepsFollowTheSections() {
        XCTAssertEqual(BackupExportStep.steps(for: [.accounts, .codeRepositories, .preferences]),
                       [.accounts, .favorites, .preferences, .encrypting, .saving])
        XCTAssertEqual(BackupExportStep.steps(for: Set(BackupSection.allCases)), BackupExportStep.allCases)
    }

    func testImportStepsNeedTheSelectionAndTheFile() {
        let selection = BackupImportSelection(accountIds: ["a"], dataItems: [.home, .push, .authenticator])
        XCTAssertEqual(BackupImportStep.steps(for: selection, present: [.home, .authenticator, .projects]),
                       [.preparing, .accounts, .home, .authenticator, .finishing])
        XCTAssertEqual(BackupImportStep.steps(for: BackupImportSelection(), present: []), [.preparing, .finishing])
    }
}
