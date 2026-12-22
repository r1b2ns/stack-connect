import APIProviderFirebase
import XCTest
@testable import StackConnect

@MainActor
final class RemoteConfigHistoryViewModelTests: XCTestCase {

    private typealias Fixtures = RemoteConfigHistoryFixtures

    private let analytics = MockAnalyticsTracker()

    private func makeSUT(_ service: (any RemoteConfigHistoryFetching)?, keychain: MockKeyStorable? = nil) -> RemoteConfigHistoryViewModel {
        RemoteConfigHistoryViewModel(store: Fixtures.store(service, analytics: analytics, keychain: keychain), analytics: analytics)
    }

    private func numbers(_ sut: RemoteConfigHistoryViewModel) -> [String] { sut.uiState.versions.map(\.number) }

    // MARK: - List

    func testTheListIsReadOnceAndNoTemplateIsDownloadedForIt() async {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions(Array((1...10).reversed()))])
        let sut = makeSUT(service)

        await sut.loadIfNeeded()
        await sut.loadIfNeeded()

        XCTAssertEqual(numbers(sut).count, 10)
        XCTAssertEqual(service.pageRequests, [0])
        XCTAssertTrue(service.snapshotRequests.isEmpty, "Google limits template reads per minute")
        XCTAssertTrue(sut.store.isCurrent(sut.uiState.versions[0]))
        XCTAssertFalse(sut.store.isCurrent(sut.uiState.versions[1]))
    }

    func testVersionsAreGroupedByDay() {
        var state = RemoteConfigHistoryUiState(project: Fixtures.project, account: Fixtures.account)
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(43_200)
        func version(_ number: Int, _ date: Date?) -> RemoteConfigVersionInfo { RemoteConfigVersionInfo(number: String(number), date: date) }

        state.setVersions([version(5, noon), version(4, noon.addingTimeInterval(-3_600)), version(3, noon.addingTimeInterval(-86_400 * 3)),
                           version(2, nil), version(1, nil)])

        XCTAssertEqual(state.days.map { $0.versions.map(\.number) }, [["5", "4"], ["3"], ["2", "1"]])
        XCTAssertNil(state.days.last?.day)
    }

    func testTheNextPageLoadsNearTheEndAndOnlyOnce() async {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions(Array((11...30).reversed())), Fixtures.versions([11, 10, 9])])
        let sut = makeSUT(service)
        await sut.loadIfNeeded()
        XCTAssertTrue(sut.uiState.hasMore)

        await sut.loadMoreIfNeeded(after: sut.uiState.versions[0])
        XCTAssertEqual(service.pageRequests, [0])
        await sut.loadMoreIfNeeded(after: sut.uiState.versions[19])
        XCTAssertEqual(service.pageRequests, [0, 1])
        XCTAssertEqual(numbers(sut).suffix(3), ["11", "10", "9"], "A repeated version is listed once")
        XCTAssertFalse(sut.uiState.hasMore)
        await sut.loadMoreIfNeeded(after: sut.uiState.versions[21])
        XCTAssertEqual(service.pageRequests, [0, 1])
    }

    func testAFailedPageKeepsTheListAndWaitsForRetry() async {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3, 2]), Fixtures.versions([1])])
        service.pageErrors = [1: URLError(.notConnectedToInternet)]
        let sut = makeSUT(service)
        await sut.loadIfNeeded()

        await sut.loadMoreIfNeeded(after: sut.uiState.versions[1])
        XCTAssertTrue(sut.uiState.pageFailed)
        XCTAssertNil(sut.uiState.failure)
        XCTAssertEqual(numbers(sut), ["3", "2"])

        await sut.loadMoreIfNeeded(after: sut.uiState.versions[1])
        XCTAssertEqual(service.pageRequests, [0, 1], "Scrolling doesn't retry by itself")
        service.pageErrors = [:]
        await sut.loadMore()
        XCTAssertFalse(sut.uiState.pageFailed)
        XCTAssertEqual(numbers(sut), ["3", "2", "1"])
    }

    func testNeverPublishedAndOnlyOneVersion() async {
        let empty = makeSUT(StubRemoteConfigHistory(pages: [[]]))
        XCTAssertFalse(empty.uiState.neverPublished, "Not before reading")
        await empty.loadIfNeeded()
        XCTAssertTrue(empty.uiState.neverPublished)

        let single = makeSUT(StubRemoteConfigHistory(pages: [Fixtures.versions([12])]))
        await single.loadIfNeeded()
        XCTAssertTrue(single.uiState.hasOnlyOneVersion)

        let paged = makeSUT(StubRemoteConfigHistory(pages: [Fixtures.versions([12]), Fixtures.versions([11])]))
        await paged.loadIfNeeded()
        XCTAssertFalse(paged.uiState.hasOnlyOneVersion, "There is another page")
    }

    func testRefreshIsTrackedWithItsOutcomeOnly() async {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([2, 1])])
        let sut = makeSUT(service)
        await sut.refresh()
        service.pageErrors = [0: Fixtures.httpError(500)]
        await sut.refresh()
        XCTAssertEqual(analytics.actions(of: .refresh), [
            .action(.refresh, on: .remoteConfigVersions, result: .success), .action(.refresh, on: .remoteConfigVersions, result: .failure)
        ])
    }

    // MARK: - Previous and next

    func testPreviousIsTheNextOneOfTheListEvenAcrossPagesAndGaps() async throws {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([47, 45]), Fixtures.versions([41, 40])])
        let store = Fixtures.store(service)
        try await store.reload()

        let gap = try await store.previous(of: store.versions[0])
        XCTAssertEqual(gap?.number, "45", "Not #46")
        XCTAssertEqual(service.pageRequests, [0])

        let nextPage = try await store.previous(of: store.versions[1])
        XCTAssertEqual(nextPage?.number, "41")
        XCTAssertEqual(service.pageRequests, [0, 1])

        let oldest = try await store.previous(of: store.versions[3])
        XCTAssertNil(oldest)
        XCTAssertEqual(store.next(of: store.versions[2])?.number, "45")
        XCTAssertNil(store.next(of: store.versions[0]))
    }

    func testTwoRequestsForTheSamePageShareIt() async throws {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3]), Fixtures.versions([2])])
        let store = Fixtures.store(service)
        try await store.reload()
        async let first: Void = store.loadMore()
        async let second: Void = store.loadMore()
        _ = try await (first, second)
        XCTAssertEqual(service.pageRequests, [0, 1])
        XCTAssertEqual(store.versions.map(\.number), ["3", "2"])
    }

    func testAnExpiredVersionLeavesTheList() async throws {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3, 2, 1])])
        service.snapshotErrors = ["2": RemoteConfigHistoryError.versionExpired("2")]
        let sut = makeSUT(service)
        await sut.loadIfNeeded()
        do {
            _ = try await sut.store.snapshot(of: sut.uiState.versions[1])
            XCTFail("Expired")
        } catch {
            XCTAssertEqual(error as? RemoteConfigHistoryError, .versionExpired("2"))
        }
        XCTAssertEqual(numbers(sut), ["3", "1"])
    }

    // MARK: - Failures

    func testEveryFailureHasItsReason() async throws {
        let denied = #"{"error": {"code": 403, "status": "PERMISSION_DENIED", "message": "The caller does not have permission"}}"#
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([1])])
        let sut = makeSUT(service)
        func reason(_ error: Error) async -> RemoteConfigLoadFailure.Reason? {
            service.pageErrors = [0: error]
            await sut.reload()
            return sut.uiState.failure?.reason
        }

        guard case .accessDenied(let request)? = await reason(Fixtures.httpError(403, denied)) else { return XCTFail("No role") }
        XCTAssertEqual(request.feature, .remoteConfig)
        XCTAssertEqual(request.consoleLink.kind, .iam)
        XCTAssertEqual(request.member, FakeFirebaseCatalog.northwindClientEmail)
        XCTAssertEqual(sut.uiState.failure?.message, request.screenMessage)

        guard case .apiDisabled(let url)? = await reason(Fixtures.httpError(403, ScriptedFirebaseExecutor.serviceDisabledJSON)) else {
            return XCTFail("API disabled")
        }
        XCTAssertNotNil(url)

        let limited = await reason(Fixtures.httpError(429))
        XCTAssertEqual(limited, .rateLimited)
        let offline = await reason(APIProviderFirebase.Error.requestExecutorError(URLError(.notConnectedToInternet)))
        XCTAssertEqual(offline, .other)
        XCTAssertEqual(sut.uiState.failure?.category, .network)

        service.pageErrors = [:]
        await sut.reload()
        XCTAssertNil(sut.uiState.failure)
        XCTAssertEqual(numbers(sut), ["1"])
    }

    func testWithoutCredentialsItSaysSo() async {
        let sut = makeSUT(nil, keychain: MockKeyStorable())
        await sut.loadIfNeeded()
        XCTAssertEqual(sut.uiState.failure?.reason, .noCredentials)
    }

    /// Google sign-in without the scope: asked first, never a certain 403.
    func testGoogleSignInWithoutTheScopeCallsNoAPI() async {
        let account = GoogleSignInFirebaseFixtures.account()
        let keychain = MockKeyStorable()
        GoogleSignInFirebaseFixtures.storeCredentials(for: account, in: keychain)
        let auth = GoogleSignInFirebaseFixtures.auth()
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([1])])
        let store = RemoteConfigHistoryStore(project: Fixtures.project, account: account, service: service, keychain: keychain,
                                             analytics: analytics, googleAuth: auth)
        let sut = RemoteConfigHistoryViewModel(store: store, analytics: analytics)

        await sut.loadIfNeeded()

        XCTAssertNotNil(sut.uiState.googleAccessPrompt)
        XCTAssertTrue(service.pageRequests.isEmpty)
        XCTAssertNil(sut.uiState.failure)
    }

    // MARK: - Entry row

    func testEntrySubtitle() {
        let version = RemoteConfigVersionInfo(number: "47", date: Date().addingTimeInterval(-7_200),
                                              author: .person(name: "Mateus Rocha", email: "mateus.rocha@northwind.example"))
        let subtitle = RemoteConfigHistoryCopy.entrySubtitle(version)
        XCTAssertTrue(subtitle.hasPrefix("#47 · "))
        XCTAssertTrue(subtitle.hasSuffix(" · Mateus Rocha"))
        XCTAssertEqual(RemoteConfigHistoryCopy.entrySubtitle(RemoteConfigVersionInfo(number: "1")), "#1", "A legacy version")
        XCTAssertFalse(RemoteConfigHistoryCopy.rowDetail(RemoteConfigVersionInfo(number: "1")).isEmpty, "Never an empty row")
    }

    func testAnOldVersionShowsItsYear() throws {
        let old = try XCTUnwrap(Calendar.current.date(byAdding: .year, value: -2, to: Date()))
        XCTAssertTrue(RemoteConfigHistoryCopy.dayTitle(old).contains(String(Calendar.current.component(.year, from: old))))
    }
}
