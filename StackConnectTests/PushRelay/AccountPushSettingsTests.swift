import XCTest
import StackProtocols
@testable import StackConnect

/// Settings › Accounts › an account › "Push Notifications" (no feature
/// flag): which accounts show the row, the screen it opens and its scope to
/// that account.
@MainActor
final class AccountPushSettingsTests: XCTestCase {

    /// No flag set: push is always on.
    private let pushOn = FeatureFlags.testing([:])

    private func account(_ provider: ProviderType, id: String = "acc-1") -> AccountModel {
        AccountModel(id: id, name: "Account", providerType: provider)
    }

    // MARK: - Destination per provider

    func testEveryProviderWithPushSettingsHasItsScreen() {
        XCTAssertEqual(AccountPushSettingsDestination(provider: .github), .codeHost(.github))
        XCTAssertEqual(AccountPushSettingsDestination(provider: .gitlab), .codeHost(.gitlab))
        XCTAssertEqual(AccountPushSettingsDestination(provider: .azureDevOps), .codeHost(.azureDevOps))
        XCTAssertEqual(AccountPushSettingsDestination(provider: .apple), .appStoreConnect)
        XCTAssertEqual(AccountPushSettingsDestination(provider: .googlePlay), .googlePlay)
        XCTAssertNil(AccountPushSettingsDestination(provider: .firebase), "Firebase has no push settings")
    }


    func testEachKindHasItsOwnSubtitle() {
        let subtitles = [AccountPushSettingsDestination.codeHost(.github), .appStoreConnect, .googlePlay].map(\.subtitle)

        XCTAssertEqual(Set(subtitles).count, 3)
        XCTAssertEqual(AccountPushSettingsDestination.codeHost(.gitlab).subtitle, AccountPushSettingsDestination.codeHost(.azureDevOps).subtitle)
        XCTAssertFalse(subtitles.contains(where: \.isEmpty))
    }

    // MARK: - Account detail

    private func makeDetail(_ account: AccountModel, featureFlags: FeatureFlags) -> SettingsAccountDetailViewModel {
        SettingsAccountDetailViewModel(
            account: account,
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: featureFlags,
            statusProvider: MockAccountStatusProvider(),
            notificationCenter: NotificationCenter()
        )
    }

    /// Regression: the row shows with no flag set.
    func testTheAccountDetailShowsPushNotificationsPerProviderWithNoFlagSet() {
        XCTAssertEqual(makeDetail(account(.github), featureFlags: pushOn).uiState.pushSettings, .codeHost(.github))
        XCTAssertEqual(makeDetail(account(.gitlab), featureFlags: pushOn).uiState.pushSettings, .codeHost(.gitlab))
        XCTAssertEqual(makeDetail(account(.azureDevOps), featureFlags: pushOn).uiState.pushSettings, .codeHost(.azureDevOps))
        XCTAssertEqual(makeDetail(account(.apple), featureFlags: pushOn).uiState.pushSettings, .appStoreConnect)
        XCTAssertEqual(makeDetail(account(.googlePlay), featureFlags: pushOn).uiState.pushSettings, .googlePlay)
        XCTAssertNil(makeDetail(account(.firebase), featureFlags: pushOn).uiState.pushSettings)
    }



    // MARK: - Route

    func testTheRowPushesItsProvidersScreenForTheAccount() async {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        await sut.navigateToPushSettings(for: account(.github, id: "gh"))?.value
        await sut.navigateToPushSettings(for: account(.gitlab, id: "gl"))?.value
        await sut.navigateToPushSettings(for: account(.azureDevOps, id: "ado"))?.value
        await sut.navigateToPushSettings(for: account(.apple, id: "asc"))?.value
        await sut.navigateToPushSettings(for: account(.googlePlay, id: "play"))?.value
        XCTAssertNil(sut.navigateToPushSettings(for: account(.firebase, id: "fb")))

        XCTAssertEqual(routes, [
            .accountPushSettings(.codeHost(.github), accountId: "gh"),
            .accountPushSettings(.codeHost(.gitlab), accountId: "gl"),
            .accountPushSettings(.codeHost(.azureDevOps), accountId: "ado"),
            .accountPushSettings(.appStoreConnect, accountId: "asc"),
            .accountPushSettings(.googlePlay, accountId: "play")
        ], "Firebase has no push settings: nothing is pushed")
    }

    // MARK: - Account scope

    func testTheScopeKeepsOnlyTheAccountItWasOpenedFor() {
        let accounts = [account(.apple, id: "a"), account(.apple, id: "b"), account(.apple, id: "c")]

        XCTAssertEqual(accounts.scoped(to: "b").map(\.id), ["b"])
        XCTAssertEqual(accounts.scoped(to: nil).map(\.id), ["a", "b", "c"], "Opened from Settings › Push: every account")
        XCTAssertTrue(accounts.scoped(to: "gone").isEmpty, "A removed account: the screen's empty state")
    }

    // MARK: - Analytics

    func testTheRowTapIsTrackable() {
        XCTAssertEqual(AnalyticsButton.accountPushSettings.rawValue, "account_push_settings")
        XCTAssertLessThanOrEqual(AnalyticsButton.accountPushSettings.rawValue.count, FirebaseAnalyticsPayload.maxStringValueLength)
    }
}
