import APIProviderFirebase
import XCTest
@testable import StackConnect

private typealias Fixtures = RemoteConfigHistoryFixtures

@MainActor
final class RemoteConfigVersionDetailTests: XCTestCase {

    private let analytics = MockAnalyticsTracker()

    private func makeSUT(_ number: String, pages: [[RemoteConfigVersionInfo]], templates: [String: String] = [:],
                         errors: [String: Error] = [:]) async throws -> (RemoteConfigVersionDetailViewModel, StubRemoteConfigHistory) {
        let service = StubRemoteConfigHistory(pages: pages, templates: templates)
        service.snapshotErrors = errors
        let store = Fixtures.store(service, analytics: analytics)
        try await store.reload()
        let version = try XCTUnwrap(store.version(number: number))
        return (RemoteConfigVersionDetailViewModel(version: version, store: store, analytics: analytics), service)
    }

    private func base(_ sut: RemoteConfigVersionDetailViewModel) -> String? {
        switch sut.uiState.content {
        case .changes(let base, _), .noChanges(let base), .unrecognized(let base, _): return base.number
        case .firstVersion, .noEarlierVersion, nil: return nil
        }
    }

    // MARK: - What it is compared with

    /// Numbers can have gaps: the base is the next one of the list.
    func testComparesWithTheVersionBeforeInTheList() async throws {
        let (sut, service) = try await makeSUT("9", pages: [Fixtures.versions([9, 6, 5])],
                                               templates: ["9": Fixtures.template("b"), "6": Fixtures.template("a")])
        XCTAssertEqual(sut.uiState.version.number, "9", "The header shows at once")
        XCTAssertNil(sut.uiState.content)
        await sut.load()

        XCTAssertEqual(base(sut), "6")
        XCTAssertEqual(sut.uiState.diff?.parameters.map(\.name), ["p"])
        XCTAssertEqual(Set(service.snapshotRequests), ["9", "6"])
        await sut.load()
        XCTAssertEqual(service.snapshotRequests.count, 2, "Coming back reads nothing")
    }

    func testTheLastOneOfAPageReadsTheNextPageForItsBase() async throws {
        let (sut, service) = try await makeSUT("8", pages: [Fixtures.versions([9, 8]), Fixtures.versions([7])],
                                               templates: ["8": Fixtures.template("b"), "7": Fixtures.template("a")])
        await sut.load()
        XCTAssertEqual(base(sut), "7")
        XCTAssertEqual(service.pageRequests, [0, 1])
        XCTAssertFalse(sut.store.hasMore)
    }

    func testTheListLearnsOfAPageReadByTheDetail() async throws {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([2]), Fixtures.versions([1])])
        let list = RemoteConfigHistoryViewModel(store: Fixtures.store(service, analytics: analytics), analytics: analytics)
        await list.loadIfNeeded()
        XCTAssertTrue(list.uiState.hasMore)
        await RemoteConfigVersionDetailViewModel(version: list.uiState.versions[0], store: list.store, analytics: analytics).load()
        XCTAssertFalse(list.uiState.hasMore, "No spinner left at the end")
        XCTAssertEqual(list.uiState.versions.map(\.number), ["2", "1"])
    }

    // MARK: - Special cases

    func testFirstVersionShowsItsContent() async throws {
        let (sut, _) = try await makeSUT("1", pages: [Fixtures.versions([1])], templates: ["1": Fixtures.template("a")])
        await sut.load()
        guard case .firstVersion(let contents)? = sut.uiState.content else { return XCTFail("First version") }
        XCTAssertEqual(contents.parameterCount, 1)
        XCTAssertNil(sut.uiState.diff, "Not as added parameters")
    }

    func testTheOldestOneKeptHasNothingToCompareWith() async throws {
        let (sut, service) = try await makeSUT("41", pages: [Fixtures.versions([41])])
        await sut.load()
        XCTAssertEqual(sut.uiState.content, .noEarlierVersion)
        XCTAssertTrue(service.snapshotRequests.isEmpty)
    }

    func testAnExpiredBaseLeavesTheList() async throws {
        let (sut, _) = try await makeSUT("41", pages: [Fixtures.versions([41, 40])], errors: ["40": RemoteConfigHistoryError.versionExpired("40")])
        await sut.load()
        XCTAssertEqual(sut.uiState.content, .noEarlierVersion)
        XCTAssertEqual(sut.store.versions.map(\.number), ["41"])
    }

    func testAnExpiredVersionOffersTheListAgain() async throws {
        let (sut, service) = try await makeSUT("41", pages: [Fixtures.versions([42, 41, 40])],
                                               errors: ["41": RemoteConfigHistoryError.versionExpired("41")])
        await sut.load()
        XCTAssertEqual(sut.uiState.failure?.reason, .versionExpired("41"))
        XCTAssertFalse(sut.uiState.isLoading)
        service.setPages([Fixtures.versions([42])])
        await sut.reloadList()
        XCTAssertEqual(sut.store.versions.map(\.number), ["42"])
    }

    func testSameContentIsPublishedWithNoChanges() async throws {
        let (sut, _) = try await makeSUT("2", pages: [Fixtures.versions([2, 1])],
                                         templates: ["1": Fixtures.template("a"), "2": Fixtures.template("a")])
        await sut.load()
        XCTAssertEqual(sut.uiState.content, .noChanges(base: RemoteConfigVersionInfo(number: "1")))
    }

    func testAnUnknownFieldIsNeverNoChanges() async throws {
        let newer = #"{"parameters": {"p": {"defaultValue": {"value": "a"}, "releaseStage": "PREVIEW"}}}"#
        let (sut, _) = try await makeSUT("2", pages: [Fixtures.versions([2, 1])], templates: ["1": Fixtures.template("a"), "2": newer])
        await sut.load()
        guard case .unrecognized(_, let route)? = sut.uiState.content, case .change(_, let new, .lines(let diff, _)) = route.content else {
            return XCTFail("The raw JSON's diff")
        }
        XCTAssertTrue(new.contains("releaseStage"))
        XCTAssertGreaterThan(diff.additions, 0)
        XCTAssertEqual(route.versions, "#1 → #2")
    }

    // MARK: - Failures

    func testAFailureKeepsTheHeaderAndCanBeRetried() async throws {
        let (sut, service) = try await makeSUT("2", pages: [Fixtures.versions([2, 1])],
                                               templates: ["1": Fixtures.template("a"), "2": Fixtures.template("b")],
                                               errors: ["1": Fixtures.httpError(429)])
        await sut.load()
        XCTAssertEqual(sut.uiState.failure?.reason, .rateLimited)
        XCTAssertEqual(sut.uiState.version.number, "2")

        service.snapshotErrors = [:]
        await sut.retry()
        XCTAssertNil(sut.uiState.failure)
        XCTAssertEqual(base(sut), "1")
    }

    func testShowsAnotherVersionInPlace() async throws {
        let (sut, _) = try await makeSUT("3", pages: [Fixtures.versions([3, 2, 1])],
                                         templates: ["1": Fixtures.template("a"), "2": Fixtures.template("b"), "3": Fixtures.template("c")])
        await sut.load()
        sut.setQuery("p")
        sut.show(try XCTUnwrap(sut.store.version(number: "2")))
        XCTAssertNil(sut.uiState.content)
        XCTAssertEqual(sut.uiState.query, "")
        await sut.load()
        XCTAssertEqual(base(sut), "1")
    }

    // MARK: - Filters and search

    private static let many = """
    {"conditions": [{"name": "Beta", "expression": "true"}], "parameters": {
      "a": {"defaultValue": {"value": "1"}}, "b": {"defaultValue": {"value": "1"}}, "c": {"defaultValue": {"value": "1"}},
      "d": {"defaultValue": {"value": "1"}, "conditionalValues": {"Beta": {"value": "2"}}}, "old": {"defaultValue": {"value": "2"}}
    }}
    """

    func testFiltersAndSearch() async throws {
        let older = #"{"parameters": {"old": {"defaultValue": {"value": "1"}}, "gone": {"defaultValue": {"value": "1"}}}}"#
        let (sut, _) = try await makeSUT("2", pages: [Fixtures.versions([2, 1])], templates: ["1": older, "2": Self.many])
        await sut.load()

        XCTAssertEqual(sut.uiState.filters, [.all, .added, .changed, .removed])
        XCTAssertEqual(sut.uiState.filterCounts, [.all: 7, .added: 5, .changed: 1, .removed: 1])

        sut.setFilter(.removed)
        XCTAssertEqual(sut.uiState.visible.parameters.map(\.name), ["gone"])
        sut.setFilter(.all)
        sut.setQuery("beta")
        XCTAssertEqual(sut.uiState.visible.parameters.map(\.name), ["d"], "By condition")
        XCTAssertEqual(sut.uiState.visible.conditions.map(\.name), ["Beta"])
        sut.setQuery("nothing")
        XCTAssertTrue(sut.uiState.visible.isEmpty)
        XCTAssertEqual(sut.uiState.diff?.changeCount, 7, "The whole diff stays")

        let sent = String(describing: analytics.trackedEvents)
        for secret in ["Beta", "beta", "gone", "trailhead", "northwind"] { XCTAssertFalse(sent.contains(secret), secret) }
    }

    func testAShortListHasNoFilters() async throws {
        let (sut, _) = try await makeSUT("2", pages: [Fixtures.versions([2, 1])],
                                         templates: ["1": Fixtures.template("a"), "2": Fixtures.template("b")])
        await sut.load()
        XCTAssertTrue(sut.uiState.filters.isEmpty)
        XCTAssertEqual(sut.uiState.diff?.isSearchable, false)
    }

    // MARK: - Contents

    func testContentsKeepTheOrderAndTheGroups() async throws {
        let template = """
        {"conditions": [{"name": "Z", "expression": "true"}, {"name": "A", "expression": "false"}],
         "parameters": {"loose": {"defaultValue": {"value": "x"}}},
         "parameterGroups": {"Maps": {"description": "Tiles", "parameters": {
           "style": {"valueType": "JSON", "defaultValue": {"value": "{\\"b\\":1,\\"a\\":2}"}}}}}}
        """
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3])], templates: ["3": template])
        let store = Fixtures.store(service, analytics: analytics)
        let sut = RemoteConfigVersionContentsViewModel(version: RemoteConfigVersionInfo(number: "3"), store: store)
        await sut.load()

        let contents = try XCTUnwrap(sut.uiState.contents)
        XCTAssertEqual(contents.conditions.map(\.condition.name), ["Z", "A"])
        XCTAssertEqual(contents.groups.map(\.name), ["Maps", nil])
        XCTAssertEqual(contents.groups.first?.parameters.first?.jsonLineCount, 4)

        sut.setQuery("a")
        XCTAssertEqual(sut.uiState.visible?.conditions.map(\.priority), [2], "Its own place, not the result's")
        sut.setQuery("loose")
        XCTAssertEqual(sut.uiState.visible?.groups.flatMap { $0.parameters.map(\.name) }, ["loose"])
    }

    func testContentsOfAnExpiredVersion() async {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3])])
        service.snapshotErrors = ["3": RemoteConfigHistoryError.versionExpired("3")]
        let sut = RemoteConfigVersionContentsViewModel(version: RemoteConfigVersionInfo(number: "3"), store: Fixtures.store(service, analytics: analytics))
        await sut.load()
        XCTAssertEqual(sut.uiState.failure?.reason, .versionExpired("3"))
        service.snapshotErrors = [:]
        await sut.retry()
        XCTAssertNotNil(sut.uiState.contents)
    }

    // MARK: - Fake data

    /// Every published version of the demo opens: no state without a way out.
    func testEveryFakeVersionOpens() async throws {
        for project in FakeFirebaseCatalog.projects.map(\.projectId) {
            let versions = FakeRemoteConfigHistory.versions(for: project, clock: FakeClock())
            let templates = try versions.reduce(into: [String: String]()) { result, version in
                guard let template = version.template else { return }
                result[String(version.number)] = String(decoding: try JSONSerialization.data(withJSONObject: template), as: UTF8.self)
            }
            let service = StubRemoteConfigHistory(pages: [Fixtures.versions(versions.map(\.number))], templates: templates)
            let store = Fixtures.store(service, analytics: analytics)
            try await store.reload()
            for version in store.versions where templates[version.number] != nil {
                let sut = RemoteConfigVersionDetailViewModel(version: version, store: store, analytics: analytics)
                await sut.load()
                XCTAssertNotNil(sut.uiState.content, "\(project) \(version.number)")
            }
        }
    }
}

// MARK: - Long values

@MainActor
final class RemoteConfigValueViewModelTests: XCTestCase {

    private let analytics = MockAnalyticsTracker()

    private func makeSUT(_ content: RemoteConfigValueRoute.Content, isJSON: Bool = true) async -> RemoteConfigValueViewModel {
        let sut = RemoteConfigValueViewModel(
            route: RemoteConfigValueRoute(parameter: "p", title: "Default Value", versions: "#1 → #2", isJSON: isJSON, content: content),
            analytics: analytics
        )
        await sut.load()
        return sut
    }

    func testLinesAndOnlyChanges() async {
        let old = #"{"a":1,"b":2,"c":3}"#, new = #"{"a":1,"b":5,"c":3}"#
        let sut = await makeSUT(.change(from: old, to: new, .lines(from: JSONTextFormatter.canonical(old) ?? "",
                                                                   to: JSONTextFormatter.canonical(new) ?? "", isJSON: true)))
        XCTAssertEqual(sut.uiState.rows?.count, 6)
        XCTAssertEqual(sut.uiState.rows?.contains { $0.kind == .hunk }, false, "One block needs no header")
        XCTAssertTrue(sut.uiState.hasSortedKeys)
        XCTAssertEqual(sut.uiState.copyText, new, "As it was published")

        sut.setShowsOnlyChanges(true)
        XCTAssertEqual(sut.uiState.rows?.map(\.kind), [.removed, .added])
        sut.setWrapsLines(false)
        sut.valueCopied()
        XCTAssertEqual(analytics.trackedEvents.count, 3)
        XCTAssertFalse(String(describing: analytics.trackedEvents).contains("Default Value"))
    }

    func testBothTextsWhenThereAreNoLines() async {
        let sut = await makeSUT(.change(from: "{}", to: "{ }", .formattingOnly))
        XCTAssertTrue(sut.uiState.showsSides)
        XCTAssertFalse(sut.uiState.hasSortedKeys)
        XCTAssertEqual(sut.uiState.rows?.map(\.text), ["{ }"])
        sut.setSide(.before)
        XCTAssertEqual(sut.uiState.rows?.map(\.text), ["{}"])
        XCTAssertEqual(sut.uiState.copyText, "{}")
    }

    /// Nothing of a very long line is cut.
    func testALongLineGoesOnInTheNextRows() async {
        let text = String(repeating: "abcdefghij", count: 260)
        let sut = await makeSUT(.single(text), isJSON: false)
        XCTAssertEqual(sut.uiState.rows?.map(\.text).joined(), text)
        XCTAssertEqual(sut.uiState.rows?.compactMap(\.newNumber), [1])
        XCTAssertNil(sut.uiState.diff)
    }

    func testASingleJSONValueIsIndented() async {
        let sut = await makeSUT(.single(#"{"b":1,"a":2}"#))
        XCTAssertEqual(sut.uiState.rows?.count, 4)
        XCTAssertEqual(sut.uiState.copyText, #"{"b":1,"a":2}"#)
    }
}
