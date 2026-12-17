import XCTest
import StackProtocols
@testable import StackConnect

/// How many App Store reviews a sync reads per app. Every run reads only the
/// newest page (`fetchRecentReviews`: one `fetchCustomerReviewsPage` call
/// sorted `-createdDate`, `links.next` never followed) of 10 reviews, in a
/// lightweight (background / silent push) run as in a full one. The reviews
/// already stored stay (older ones are never deleted by a sync), and a review
/// not stored before is still notified as new by a lightweight run.
@MainActor
final class SyncServiceReviewPagingTests: XCTestCase {

    private var sut: StackConnect.SyncService!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var connection: MockAppleAccountSyncing!
    private var notifications: RecordingSyncNotificationScheduler!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        connection = MockAppleAccountSyncing()
        notifications = RecordingSyncNotificationScheduler()
        let connection = connection!
        sut = StackConnect.SyncService(
            storage: storage,
            keychain: keychain,
            appleConnectionFactory: { _ in connection },
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            notificationScheduler: notifications,
            featureFlags: .googlePlayOn
        )
    }

    override func tearDown() async throws {
        sut = nil
        storage = nil
        keychain = nil
        connection = nil
        notifications = nil
        try await super.tearDown()
    }

    // MARK: - Page size

    func testLightweightRunReadsOnlyTheNewestPageOfEachApp() async throws {
        try await makeAccount(apps: ["app-1", "app-2"], reviewsPerApp: 60)

        await sut.syncAll(mode: .lightweight).value

        XCTAssertEqual(connection.fetchedReviewsForAppIds.sorted(), ["app-1", "app-2"], "One page call per app, never a second page")
        XCTAssertEqual(connection.fetchedReviewLimits, [10, 10])
    }

    /// Regression: a page of 3 lost the notifications of a 4th and later
    /// review arriving between two silent pushes.
    func testLightweightRunNotifiesMoreThanThreeNewReviews() async throws {
        try await makeAccount(apps: ["app-1"], reviewsPerApp: 5)

        await sut.syncAll(mode: .lightweight).value

        XCTAssertEqual(notifications.newReviews.count, 5)
    }

    func testFullRunReadsTheSameNewestPage() async throws {
        try await makeAccount(apps: ["app-1"], reviewsPerApp: 60)

        await sut.syncAll(mode: .full).value

        XCTAssertEqual(connection.fetchedReviewsForAppIds, ["app-1"])
        XCTAssertEqual(connection.fetchedReviewLimits, [10])
    }

    // MARK: - Merge

    func testLightweightRunKeepsOlderStoredReviewsAndNotifiesOnlyTheNewOne() async throws {
        let account = try await makeAccount(apps: ["app-1"], reviewsPerApp: 0)
        // Stored by an earlier run: older reviews past the newest page.
        for id in ["old-1", "old-2", "old-3", "old-4"] {
            try await storage.save(review(id), id: "review.app-1.\(id)")
        }
        try await storage.save(review("r2"), id: "review.app-1.r2")
        try await storage.save(review("r3"), id: "review.app-1.r3")
        // Newest first: one new review on top of two already stored.
        connection.reviews = ["app-1": [review("r1"), review("r2"), review("r3"), review("old-1")]]

        await sut.syncAll(mode: .lightweight).value

        let stored = try await storage.fetchAll(CustomerReviewModel.self).map(\.id).sorted()
        XCTAssertEqual(stored, ["old-1", "old-2", "old-3", "old-4", "r1", "r2", "r3"], "Nothing older is deleted")
        XCTAssertEqual(notifications.newReviews.map(\.reviewId), ["r1"])
        XCTAssertEqual(notifications.newReviews.first?.accountId, account.id)
    }

    // MARK: - Helpers

    @discardableResult
    private func makeAccount(apps: [String], reviewsPerApp: Int) async throws -> AccountModel {
        let account = AccountModel(name: "Apple", providerType: .apple)
        try await storage.save(account, id: account.id)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "key", privateKey: "pk"),
                           forKey: "credentials.\(account.id)")
        connection.apps = apps.map { StackProtocols.AppInfo(id: $0, name: $0, bundleId: "com.\($0)", platform: nil) }
        connection.reviews = Dictionary(uniqueKeysWithValues: apps.map { app in
            (app, (0..<reviewsPerApp).map { review("\(app)-r\($0)") })
        })
        return account
    }

    private func review(_ id: String) -> CustomerReviewModel {
        CustomerReviewModel(id: id, rating: 5, title: "Great", body: nil, reviewerNickname: nil, createdDate: .now,
                            territory: nil, responseId: nil, responseBody: nil, responseState: nil, responseDate: nil,
                            appId: "app-1")
    }
}
