import XCTest
@testable import StackConnect

/// Settings › Authenticator Settings: hidden codes and grouping. Locking left
/// for the app lock (`AppLockSettingsViewModelTests`).
@MainActor
final class AuthenticatorSettingsViewModelTests: XCTestCase {

    private var preferences: AuthenticatorPreferences!
    private var center: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        preferences = AuthenticatorFixtures.preferences()
        center = NotificationCenter()
    }

    private func makeSUT() -> AuthenticatorSettingsViewModel {
        AuthenticatorSettingsViewModel(preferences: preferences, notificationCenter: center)
    }

    func testDefaults() {
        let sut = makeSUT()

        XCTAssertFalse(sut.uiState.hideCodes)
        XCTAssertTrue(sut.uiState.groupByLinkedAccount)
    }

    func testTogglesPersistAndNotify() {
        let sut = makeSUT()
        var notifications = 0
        let observer = center.addObserver(forName: .authenticatorPreferencesDidChange, object: nil, queue: nil) { _ in
            notifications += 1
        }
        defer { center.removeObserver(observer) }

        sut.setHideCodes(true)
        sut.setGroupByLinkedAccount(false)

        XCTAssertTrue(preferences.hideCodes)
        XCTAssertFalse(preferences.groupByLinkedAccount)
        XCTAssertTrue(sut.uiState.hideCodes)
        XCTAssertFalse(sut.uiState.groupByLinkedAccount)
        XCTAssertEqual(notifications, 2)
    }
}
