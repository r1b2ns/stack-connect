import Combine
import XCTest
@testable import StackConnect

/// The webhook removal screen after the push subscription lapsed
/// (`PushWebhookRemovalViewModel`): the accounts gone through one by one,
/// then all removed, some left (what to check, Try Again) or failed (Try
/// Again); Close hands back to the screen underneath. Fictional values only.
@MainActor
final class PushWebhookRemovalViewModelTests: XCTestCase {

    private var remover: MockPushWebhooksRemover!
    private var system: MockAccountDeletionSystem!
    private var closeCount = 0
    private var cancellables: Set<AnyCancellable> = []

    private let github = PushWebhookRemovalAccount(id: "gh.1", name: "Octo Team", providerType: .github)
    private let apple = PushWebhookRemovalAccount(id: "asc.1", name: "Example Apps", providerType: .apple)

    override func setUp() async throws {
        try await super.setUp()
        remover = MockPushWebhooksRemover()
        system = MockAccountDeletionSystem()
        closeCount = 0
    }

    override func tearDown() async throws {
        remover = nil
        system = nil
        cancellables = []
        try await super.tearDown()
    }

    private func makeViewModel() -> PushWebhookRemovalViewModel {
        PushWebhookRemovalViewModel(remover: remover, system: system) { [weak self] in self?.closeCount += 1 }
    }

    private func leftover(_ name: String, hookId: String) -> AccountDeletionLeftover {
        AccountDeletionLeftover(name: name, settingsURL: URL(string: "https://github.com/\(name)/settings/hooks"),
                                isDisconnected: true, itemId: hookId)
    }

    private var allRemoved: MockPushWebhooksRemover.Run {
        .init(accounts: [(github, PushHookRemovalReport(total: 2)), (apple, PushHookRemovalReport(total: 1))])
    }

    private var oneLeft: MockPushWebhooksRemover.Run {
        .init(accounts: [(github, PushHookRemovalReport(total: 2, leftovers: [leftover("octo/two", hookId: "hook-2")])),
                         (apple, PushHookRemovalReport(total: 1))])
    }

    // MARK: - Progress

    func testProgressGoesThroughTheAccountsOneByOne() async {
        remover.runs = [allRemoved]
        let sut = makeViewModel()
        var snapshots: [PushWebhookRemovalUiState] = []
        sut.$uiState.sink { snapshots.append($0) }.store(in: &cancellables)

        await sut.start()

        let running = snapshots.filter { $0.isRunning && !$0.accounts.isEmpty }
        XCTAssertTrue(running.contains { $0.accounts.map(\.state) == [.active, .pending] && $0.progress == 0 },
                      "The first account runs, the second waits")
        XCTAssertTrue(running.contains { $0.accounts.map(\.state) == [.done, .active] && $0.progress == 0.5 },
                      "Half way: the first is done")
        XCTAssertTrue(snapshots.contains { $0.isRunning && $0.accounts.isEmpty }, "Running before the accounts are known")
        XCTAssertEqual(sut.uiState.accounts.map(\.state), [.done, .done])
        XCTAssertEqual(sut.uiState.accounts.map(\.name), ["Octo Team", "Example Apps"])
        XCTAssertEqual(sut.uiState.progress, 1)
    }

    /// The screen stays on and asks for background time while it runs.
    func testKeepsTheScreenOnWhileRunning() async {
        remover.runs = [allRemoved]
        let sut = makeViewModel()

        await sut.start()

        XCTAssertEqual(system.calls, ["idleTimer(true)", "beginBackgroundWork", "idleTimer(false)", "endBackgroundWork"])
        XCTAssertEqual(system.announcements.last, PushWebhookRemovalCopy.removedTitle)
    }

    func testStartRunsOnlyOnce() async {
        remover.runs = [allRemoved]
        let sut = makeViewModel()

        await sut.start()
        await sut.start()

        XCTAssertEqual(remover.calls, 1)
    }

    // MARK: - Results

    func testEverythingRemoved() async {
        remover.runs = [allRemoved]
        let sut = makeViewModel()

        await sut.start()

        XCTAssertEqual(sut.uiState.outcome, .removed)
        XCTAssertEqual(sut.uiState.resultOutcome, .success)
        XCTAssertEqual(sut.uiState.resultTitle, PushWebhookRemovalCopy.removedTitle)
        XCTAssertFalse(sut.uiState.showsTryAgain)
        XCTAssertEqual(sut.uiState.closeTitle, AccountDeletionCopy.done)
        XCTAssertTrue(sut.uiState.leftovers.isEmpty)
        XCTAssertEqual(sut.uiState.summary.first?.value, "3")
    }

    func testSomeLeftListsWhatStayedAndOffersTryAgain() async {
        remover.runs = [oneLeft]
        let sut = makeViewModel()

        await sut.start()

        XCTAssertEqual(sut.uiState.outcome, .someLeft)
        XCTAssertEqual(sut.uiState.resultOutcome, .warning)
        XCTAssertEqual(sut.uiState.accounts.map(\.state), [.warning, .done])
        XCTAssertEqual(sut.uiState.leftovers.map(\.leftover.name), ["octo/two"])
        XCTAssertEqual(sut.uiState.leftovers.first?.providerType, .github)
        XCTAssertNotNil(sut.uiState.leftovers.first?.linkTitle, "A link to the repository's webhook settings")
        XCTAssertEqual(sut.uiState.summary.first?.value, AccountDeletionCopy.partialCount(2, of: 3))
        XCTAssertEqual(sut.uiState.summary.first?.tone, .warning)
        XCTAssertTrue(sut.uiState.showsTryAgain)
        XCTAssertEqual(sut.uiState.closeTitle, AccountDeletionCopy.close)
    }

    func testFailedWhenTheAccountsCannotBeRead() async {
        remover.runs = [.init(error: .accountsNotRead)]
        let sut = makeViewModel()

        await sut.start()

        XCTAssertEqual(sut.uiState.outcome, .failed)
        XCTAssertEqual(sut.uiState.resultOutcome, .failed)
        XCTAssertEqual(sut.uiState.resultTitle, PushWebhookRemovalCopy.failedTitle)
        XCTAssertTrue(sut.uiState.showsTryAgain)
        XCTAssertEqual(system.calls.suffix(2), ["idleTimer(false)", "endBackgroundWork"], "Released after a failure too")
    }

    // MARK: - Try Again

    func testTryAgainAfterAFailureRunsAgain() async {
        remover.runs = [.init(error: .accountsNotRead), allRemoved]
        let sut = makeViewModel()
        await sut.start()

        await sut.tryAgain()

        XCTAssertEqual(remover.calls, 2)
        XCTAssertEqual(sut.uiState.outcome, .removed)
    }

    /// The services forget a webhook once tried: a second run can't reach
    /// it, so it is still listed.
    func testTryAgainWithWebhooksLeftKeepsListingTheOnesItCannotReach() async {
        remover.runs = [oneLeft, .init()]
        let sut = makeViewModel()
        await sut.start()

        await sut.tryAgain()

        XCTAssertEqual(remover.calls, 2)
        XCTAssertEqual(sut.uiState.outcome, .someLeft)
        XCTAssertEqual(sut.uiState.leftovers.map(\.leftover.name), ["octo/two"])
        XCTAssertEqual(sut.uiState.summary.first?.value, AccountDeletionCopy.partialCount(2, of: 3))
    }

    func testTryAgainDoesNothingAfterEverythingWasRemoved() async {
        remover.runs = [allRemoved]
        let sut = makeViewModel()
        await sut.start()

        await sut.tryAgain()

        XCTAssertEqual(remover.calls, 1)
    }

    // MARK: - Close

    func testCloseHandsBackOnceFinished() async {
        remover.runs = [oneLeft]
        let sut = makeViewModel()

        sut.close()
        XCTAssertEqual(closeCount, 0, "Nothing closes while it hasn't run")

        await sut.start()
        sut.close()

        XCTAssertEqual(closeCount, 1)
    }

    func testCloseAfterAFailure() async {
        remover.runs = [.init(error: .accountsNotRead)]
        let sut = makeViewModel()
        await sut.start()

        sut.close()

        XCTAssertEqual(closeCount, 1)
        XCTAssertEqual(remover.calls, 1, "Close tries nothing more")
    }
}
