import XCTest
@testable import StackConnect

/// "From backup" on the account detail for 7 days after a restore (plan
/// `full-backup.md` §7).
@MainActor
final class BackupRestoredBadgeTests: XCTestCase {

    private let account = AccountModel(id: "acc-nw", name: "Northwind", providerType: .apple)
    private let restoredAt = Date(timeIntervalSince1970: 1_797_000_000)

    private func store(_ preferences: MockKeyStorable) -> BackupRestoredAccountsStore {
        BackupRestoredAccountsStore(preferences: preferences, now: { [restoredAt] in restoredAt })
    }

    func testTheBadgeLastsSevenDays() {
        let preferences = MockKeyStorable()
        let store = store(preferences)
        store.record(accountId: account.id)

        XCTAssertTrue(store.isRecentlyRestored(accountId: account.id, now: restoredAt))
        XCTAssertTrue(store.isRecentlyRestored(accountId: account.id, now: restoredAt.addingTimeInterval(6 * 24 * 3600)))
        XCTAssertFalse(store.isRecentlyRestored(accountId: account.id, now: restoredAt.addingTimeInterval(7 * 24 * 3600)))
        XCTAssertFalse(store.isRecentlyRestored(accountId: "other", now: restoredAt))
    }

    func testTheAccountDetailShowsIt() {
        let preferences = MockKeyStorable()
        store(preferences).record(accountId: account.id)

        let recent = makeDetail(preferences, now: restoredAt.addingTimeInterval(3600))
        XCTAssertTrue(recent.uiState.isFromBackup)

        let later = makeDetail(preferences, now: restoredAt.addingTimeInterval(8 * 24 * 3600))
        XCTAssertFalse(later.uiState.isFromBackup)

        let never = makeDetail(MockKeyStorable(), now: restoredAt)
        XCTAssertFalse(never.uiState.isFromBackup)
    }

    private func makeDetail(_ preferences: MockKeyStorable, now: Date) -> SettingsAccountDetailViewModel {
        SettingsAccountDetailViewModel(
            account: account,
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            statusProvider: MockAccountStatusProvider(),
            notificationCenter: NotificationCenter(),
            deletion: AccountDeletionTestSupport.makeSession(analytics: MockAnalyticsTracker()),
            restoredAccounts: store(preferences),
            now: { now }
        )
    }
}
