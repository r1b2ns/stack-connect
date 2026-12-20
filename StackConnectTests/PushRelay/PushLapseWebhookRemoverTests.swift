import XCTest
@testable import StackConnect

/// `PushLapseWebhookRemover`'s progress for the removal screen: the accounts
/// with a push service, then each one started and finished with its own
/// report; an unreadable account list throws (nothing removed). Fictional
/// values only.
@MainActor
final class PushLapseWebhookRemoverTests: XCTestCase {

    func testReportsEachAccountWithPushInOrder() async throws {
        let storage = MockPersistentStorable()
        let github = CodeHostFixtures.account(.github, id: "gh.1")
        let apple = AccountModel(name: "Northwind", providerType: .apple)
        let firebase = AccountModel(name: "Analytics", providerType: .firebase)
        for account in [github, apple, firebase] {
            try await storage.save(account, id: account.id)
        }
        let ci = MockCIPushSubscriptionService()
        ci.items = [.fixture(accountId: github.id, path: "octo/one", hookId: "hook-1")]
        let appStore = MockAppStorePushService()
        appStore.removalReport = PushHookRemovalReport(total: 2, leftovers: [
            AccountDeletionLeftover(name: "Example App", settingsURL: nil, isDisconnected: false, itemId: "hook-9")
        ])
        let sut = PushLapseWebhookRemover(storage: storage, ciPushSubscriptions: ci, appStorePush: appStore, googlePlayRevenue: nil)
        var events: [PushWebhookRemovalEvent] = []

        let report = try await sut.removeEveryWebhook { events.append($0) }

        guard case .planned(let planned) = events.first else { return XCTFail("Planned first") }
        XCTAssertEqual(Set(planned.map(\.id)), [github.id, apple.id], "Firebase has no push service: left out")
        let order = planned.map(\.id)
        var expected: [PushWebhookRemovalEvent] = [.planned(planned)]
        for id in order {
            expected.append(.started(accountId: id))
            expected.append(.finished(accountId: id, report: id == github.id
                ? PushHookRemovalReport(total: 1)
                : PushHookRemovalReport(total: 2, leftovers: [AccountDeletionLeftover(name: "Example App", settingsURL: nil,
                                                                                      isDisconnected: false, itemId: "hook-9")])))
        }
        XCTAssertEqual(events, expected)
        XCTAssertEqual(report.total, 3)
        XCTAssertEqual(report.leftovers.map(\.name), ["Example App"])
    }

    func testUnreadableAccountsThrowAndRemoveNothing() async {
        let storage = MockPersistentStorable()
        await storage.failFetchAll(AccountModel.self)
        let ci = MockCIPushSubscriptionService()
        let sut = PushLapseWebhookRemover(storage: storage, ciPushSubscriptions: ci, appStorePush: nil, googlePlayRevenue: nil)
        var events: [PushWebhookRemovalEvent] = []

        do {
            _ = try await sut.removeEveryWebhook { events.append($0) }
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error as? PushWebhookRemovalError, .accountsNotRead)
        }
        XCTAssertTrue(events.isEmpty)
        XCTAssertTrue(ci.removedAccounts.isEmpty)
    }

    /// Without progress (the older call): a failure removes nothing, no throw.
    func testRemovalWithoutProgressSwallowsTheFailure() async {
        let storage = MockPersistentStorable()
        await storage.failFetchAll(AccountModel.self)
        let sut = PushLapseWebhookRemover(storage: storage, ciPushSubscriptions: nil, appStorePush: nil, googlePlayRevenue: nil)

        let report = await sut.removeEveryWebhook()

        XCTAssertEqual(report, .none)
    }
}
