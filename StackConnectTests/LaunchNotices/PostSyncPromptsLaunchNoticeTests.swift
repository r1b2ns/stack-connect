import XCTest
@testable import StackConnect

/// The review request decided by `PostSyncPrompts` goes through the launch
/// notice center, and each successful foreground sync arms the post-sync
/// notices.
@MainActor
final class PostSyncPromptsLaunchNoticeTests: XCTestCase {

    private let suiteName = "PostSyncPromptsLaunchNoticeTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard

    private var reviewPrompt: ReviewPromptService!
    private var tipJarPrompt: TipJarPromptService!
    private var analytics: MockAnalyticsTracker!
    private var arbiter: SpyLaunchNoticeArbiter!

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        reviewPrompt = nil
        tipJarPrompt = nil
        analytics = nil
        arbiter = nil
        try await super.tearDown()
    }

    private func makeSUT(onLaunch launch: Int, grants: Bool = true) -> PostSyncPrompts {
        defaults.set(launch - 1, forKey: ReviewPromptService.launchCountKey)
        reviewPrompt = ReviewPromptService(defaults: defaults)
        reviewPrompt.registerLaunch()
        let supporter = StubSupporterStatus(.notSupporter)
        tipJarPrompt = TipJarPromptService(defaults: defaults, supporterStatus: supporter)
        analytics = MockAnalyticsTracker()
        arbiter = SpyLaunchNoticeArbiter()
        arbiter.grants = grants
        return PostSyncPrompts(reviewPrompt: reviewPrompt, tipJarPrompt: tipJarPrompt, analytics: analytics,
                               supporterStatus: supporter, launchNotices: arbiter)
    }

    private func completeSync(_ sut: PostSyncPrompts, error: String? = nil, isSceneActive: Bool = true) -> Bool {
        var old = SyncState()
        old.isSyncing = true
        old.lastRunMode = .full
        old.lastRunAccountCount = 2
        var new = old
        new.isSyncing = false
        new.lastError = error
        new.lastSyncedAt = .now
        return sut.handleSyncStateChange(from: old, to: new, isSceneActive: isSceneActive)
    }

    func testGrantedReviewIsRequested() {
        let sut = makeSUT(onLaunch: 12)

        XCTAssertTrue(completeSync(sut))
        XCTAssertEqual(arbiter.claims, [.reviewRequest])
        XCTAssertTrue(reviewPrompt.hasRequestedThisLaunch)
        XCTAssertEqual(analytics.actions(of: .reviewPromptRequested).count, 1)
    }

    func testDeniedReviewIsDeferredNotRequestedNorTracked() {
        let sut = makeSUT(onLaunch: 12, grants: false)

        XCTAssertFalse(completeSync(sut))
        XCTAssertFalse(reviewPrompt.hasRequestedThisLaunch)
        XCTAssertTrue(sut.hasDeferredReviewThisLaunch)
        XCTAssertTrue(analytics.actions(of: .reviewPromptRequested).isEmpty)
        XCTAssertFalse(tipJarPrompt.isCardVisible, "Never the card in a launch whose review is pending")
    }

    func testDeferredReviewIsRetriedOnALaterSync() {
        let sut = makeSUT(onLaunch: 12, grants: false)
        XCTAssertFalse(completeSync(sut))

        arbiter.grants = true
        XCTAssertTrue(completeSync(sut))
        XCTAssertFalse(tipJarPrompt.isCardVisible)
    }

    func testNoClaimWhenTheReviewRulesDoNotHold() {
        let sut = makeSUT(onLaunch: 10)

        XCTAssertFalse(completeSync(sut))
        XCTAssertTrue(arbiter.claims.isEmpty)
        XCTAssertTrue(tipJarPrompt.isCardVisible, "Launch 10 still shows the card")
    }

    func testASuccessfulForegroundSyncArmsTheCenter() {
        let sut = makeSUT(onLaunch: 10)

        _ = completeSync(sut)

        XCTAssertEqual(arbiter.syncEnds, 1)
    }

    func testFailedOrBackgroundSyncsArmNothing() {
        let sut = makeSUT(onLaunch: 10)

        _ = completeSync(sut, error: "boom")
        _ = completeSync(sut, isSceneActive: false)

        XCTAssertEqual(arbiter.syncEnds, 0)
    }
}
