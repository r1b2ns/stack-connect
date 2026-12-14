import Combine
import XCTest
import StackProtocols
@testable import StackConnect

/// Settings › Accounts › an account › "Push Notifications" (flag
/// `ciLiveActivity`): which accounts show the row, the screen it opens and
/// the scroll to the account there.
@MainActor
final class AccountPushSettingsTests: XCTestCase {

    private let pushOn = FeatureFlags.testing([.ciLiveActivity: true])
    private let pushOff = FeatureFlags.testing([.ciLiveActivity: false])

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

    func testTheRowFollowsTheFlag() {
        for provider in ProviderType.allCases where provider != .firebase {
            XCTAssertNotNil(AccountPushSettingsDestination.available(for: account(provider), featureFlags: pushOn), provider.rawValue)
            XCTAssertNil(AccountPushSettingsDestination.available(for: account(provider), featureFlags: pushOff), provider.rawValue)
        }
        XCTAssertNil(AccountPushSettingsDestination.available(for: account(.firebase), featureFlags: pushOn))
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

    func testTheAccountDetailShowsPushNotificationsPerProviderWhenTheFlagIsOn() {
        XCTAssertEqual(makeDetail(account(.github), featureFlags: pushOn).uiState.pushSettings, .codeHost(.github))
        XCTAssertEqual(makeDetail(account(.gitlab), featureFlags: pushOn).uiState.pushSettings, .codeHost(.gitlab))
        XCTAssertEqual(makeDetail(account(.azureDevOps), featureFlags: pushOn).uiState.pushSettings, .codeHost(.azureDevOps))
        XCTAssertEqual(makeDetail(account(.apple), featureFlags: pushOn).uiState.pushSettings, .appStoreConnect)
        XCTAssertEqual(makeDetail(account(.googlePlay), featureFlags: pushOn).uiState.pushSettings, .googlePlay)
        XCTAssertNil(makeDetail(account(.firebase), featureFlags: pushOn).uiState.pushSettings)
    }

    func testTheAccountDetailHidesPushNotificationsWhenTheFlagIsOff() {
        for provider in ProviderType.allCases {
            XCTAssertNil(makeDetail(account(provider), featureFlags: pushOff).uiState.pushSettings, provider.rawValue)
        }
    }

    func testTheRowAppearsWhenTheFlagTurnsOnLive() {
        let flags = FeatureFlags.testing([.ciLiveActivity: false])
        let changes = PassthroughSubject<Void, Never>()
        let sut = SettingsAccountDetailViewModel(
            account: account(.github),
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            statusProvider: MockAccountStatusProvider(),
            notificationCenter: NotificationCenter(),
            flagChanges: changes.eraseToAnyPublisher()
        )
        XCTAssertNil(sut.uiState.pushSettings)

        flags.setEnabled(true, for: .ciLiveActivity)
        changes.send()

        XCTAssertEqual(sut.uiState.pushSettings, .codeHost(.github))
    }

    // MARK: - Route

    func testTheRowPushesItsProvidersScreenForTheAccount() {
        let sut = HomeCoordinator()
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        sut.navigateToPushSettings(for: account(.github, id: "gh"))
        sut.navigateToPushSettings(for: account(.gitlab, id: "gl"))
        sut.navigateToPushSettings(for: account(.azureDevOps, id: "ado"))
        sut.navigateToPushSettings(for: account(.apple, id: "asc"))
        sut.navigateToPushSettings(for: account(.googlePlay, id: "play"))
        sut.navigateToPushSettings(for: account(.firebase, id: "fb"))

        XCTAssertEqual(routes, [
            .accountPushSettings(.codeHost(.github), accountId: "gh"),
            .accountPushSettings(.codeHost(.gitlab), accountId: "gl"),
            .accountPushSettings(.codeHost(.azureDevOps), accountId: "ado"),
            .accountPushSettings(.appStoreConnect, accountId: "asc"),
            .accountPushSettings(.googlePlay, accountId: "play")
        ], "Firebase has no push settings: nothing is pushed")
    }

    // MARK: - Scroll to the account

    func testThePushScreenScrollsOnceToTheAccountWhenItIsListed() {
        XCTAssertEqual(PushSettingsAccountFocus.target("b", in: ["a", "b"], didFocus: false), "b")
        XCTAssertNil(PushSettingsAccountFocus.target("b", in: [], didFocus: false), "Not loaded yet")
        XCTAssertNil(PushSettingsAccountFocus.target("b", in: ["a"], didFocus: false), "Hidden by the search")
        XCTAssertNil(PushSettingsAccountFocus.target("b", in: ["a", "b"], didFocus: true), "Only the first time")
        XCTAssertNil(PushSettingsAccountFocus.target(nil, in: ["a", "b"], didFocus: false), "Opened from Settings › Push")
    }

    // MARK: - Analytics

    func testTheRowTapIsTrackable() {
        XCTAssertEqual(AnalyticsButton.accountPushSettings.rawValue, "account_push_settings")
        XCTAssertLessThanOrEqual(AnalyticsButton.accountPushSettings.rawValue.count, FirebaseAnalyticsPayload.maxStringValueLength)
    }
}
