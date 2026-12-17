import XCTest
import StackProtocols
@testable import StackConnect

/// The Google Play app detail's toolbar (like the App Store Connect app
/// detail's): the pin and the "…" menu's Show / Hide write the account's
/// cached app list — the storage the Google Play app list reads — so the list
/// shows the app in Pinned or under Hidden Apps. Copy is compared through
/// `StackPinAction` / `StackHideAction`, never as literal English.
@MainActor
final class GooglePlayAppDetailPinHideTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var notificationCenter: NotificationCenter!
    private var dashboardRefreshes = 0

    private let account = AccountModel(name: "Play Team", providerType: .googlePlay)
    private let app = GooglePlayAppItem(id: "com.example.app", packageName: "com.example.app", title: "Example", isManuallyAdded: false)
    private let other = GooglePlayAppItem(id: "com.example.other", packageName: "com.example.other", title: "Other", isManuallyAdded: false)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        notificationCenter = NotificationCenter()
        dashboardRefreshes = 0
    }

    override func tearDown() async throws {
        storage = nil
        analytics = nil
        notificationCenter = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeSUT(app: GooglePlayAppItem? = nil) -> GooglePlayAppDetailViewModel {
        GooglePlayAppDetailViewModel(
            app: app ?? self.app,
            account: account,
            storage: storage,
            analytics: analytics,
            notificationCenter: notificationCenter,
            dashboardDidChange: { [weak self] _ in self?.dashboardRefreshes += 1 }
        )
    }

    private func seedList(_ apps: [GooglePlayAppItem]) async throws {
        try await storage.save(apps, id: GooglePlayAppItem.cacheKey(accountId: account.id))
    }

    private func storedList() async throws -> [GooglePlayAppItem] {
        try await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id)) ?? []
    }

    private func stored(_ packageName: String) async throws -> GooglePlayAppItem? {
        try await storedList().first { $0.packageName == packageName }
    }

    // MARK: - Pin

    func testPinPersistsInTheListStorageTracksToastsAndNotifies() async throws {
        try await seedList([app, other])
        let sut = makeSUT()
        let notified = expectation(forNotification: .googlePlayAppFlagsDidChange, object: account.id, notificationCenter: notificationCenter)

        await sut.toggleFavorite()

        await fulfillment(of: [notified], timeout: 1)
        XCTAssertTrue(sut.uiState.app.isFavorite)
        let pinned = try await stored(app.packageName)
        XCTAssertEqual(pinned?.isFavorite, true)
        let untouched = try await stored(other.packageName)
        XCTAssertEqual(untouched?.isFavorite, false, "only this app")
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackPinAction.toast(isPinned: true))
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "pin.fill")
        XCTAssertEqual(analytics.taps(of: .favorite), [.buttonTap(.favorite, on: .googlePlayAppDetail)])
        XCTAssertEqual(analytics.actions(of: .toggleFavorite), [
            .action(.toggleFavorite, on: .googlePlayAppDetail, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
        XCTAssertEqual(dashboardRefreshes, 0, "a pin doesn't change the widgets")
    }

    func testPinTwiceUnpins() async throws {
        try await seedList([app])
        let sut = makeSUT()
        await sut.toggleFavorite()

        await sut.toggleFavorite()

        XCTAssertFalse(sut.uiState.app.isFavorite)
        let unpinned = try await stored(app.packageName)
        XCTAssertEqual(unpinned?.isFavorite, false)
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackPinAction.toast(isPinned: false))
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "pin.slash.fill")
        XCTAssertEqual(analytics.actions(of: .toggleFavorite).last,
                       .action(.toggleFavorite, on: .googlePlayAppDetail, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(false)]))
    }

    func testPinRevertsWhenTheListDoesNotHoldTheApp() async throws {
        try await seedList([other])
        let sut = makeSUT()

        await sut.toggleFavorite()

        XCTAssertFalse(sut.uiState.app.isFavorite, "reverted")
        XCTAssertNil(sut.uiState.toastMessage)
        XCTAssertEqual(analytics.results(of: .toggleFavorite), [.failure])
        let list = try await storedList()
        XCTAssertEqual(list, [other], "nothing written")
    }

    // MARK: - Show / Hide

    func testHidePersistsRefreshesTheWidgetsAndToasts() async throws {
        try await seedList([app, other])
        let sut = makeSUT()

        await sut.toggleArchive()

        XCTAssertTrue(sut.uiState.app.isArchived)
        let hidden = try await stored(app.packageName)
        XCTAssertEqual(hidden?.isArchived, true)
        XCTAssertEqual(dashboardRefreshes, 1)
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackHideAction.stateToast(isHidden: true))
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "eye.slash")
        XCTAssertEqual(analytics.taps(of: .archive), [.buttonTap(.archive, on: .googlePlayAppDetail)])
        XCTAssertEqual(analytics.actions(of: .toggleArchive), [
            .action(.toggleArchive, on: .googlePlayAppDetail, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
    }

    func testShowBringsAHiddenAppBack() async throws {
        var hiddenApp = app
        hiddenApp.isArchived = true
        try await seedList([hiddenApp])
        let sut = makeSUT(app: hiddenApp)

        await sut.toggleArchive()

        XCTAssertFalse(sut.uiState.app.isArchived)
        let shown = try await stored(app.packageName)
        XCTAssertEqual(shown?.isArchived, false)
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackHideAction.stateToast(isHidden: false))
        XCTAssertEqual(analytics.taps(of: .unarchive), [.buttonTap(.unarchive, on: .googlePlayAppDetail)])
    }

    func testHideRevertsWhenTheListDoesNotHoldTheApp() async throws {
        let sut = makeSUT()

        await sut.toggleArchive()

        XCTAssertFalse(sut.uiState.app.isArchived)
        XCTAssertNil(sut.uiState.toastMessage)
        XCTAssertEqual(dashboardRefreshes, 0)
        XCTAssertEqual(analytics.results(of: .toggleArchive), [.failure])
    }

    // MARK: - Load

    func testLoadReadsTheStoredFlags() async throws {
        var storedApp = app
        storedApp.isFavorite = true
        storedApp.isArchived = true
        try await seedList([storedApp])
        let sut = makeSUT()
        XCTAssertFalse(sut.uiState.app.isFavorite, "opened with an older item")

        await sut.load()

        XCTAssertTrue(sut.uiState.app.isFavorite)
        XCTAssertTrue(sut.uiState.app.isArchived)
    }
}
