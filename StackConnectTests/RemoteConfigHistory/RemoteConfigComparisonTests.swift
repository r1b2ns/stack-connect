import APIProviderFirebase
import XCTest
@testable import StackConnect

private typealias Fixtures = RemoteConfigHistoryFixtures

@MainActor
final class RemoteConfigComparisonTests: XCTestCase {

    private let analytics = MockAnalyticsTracker()
    private let v1 = RemoteConfigVersionInfo(number: "1")
    private let v3 = RemoteConfigVersionInfo(number: "3")

    private func makeSUT(_ first: RemoteConfigVersionInfo, _ second: RemoteConfigVersionInfo, templates: [String: String] = [:],
                         errors: [String: Error] = [:]) async throws -> (RemoteConfigComparisonViewModel, StubRemoteConfigHistory) {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3, 2, 1])], templates: templates)
        service.snapshotErrors = errors
        let store = Fixtures.store(service, analytics: analytics)
        try await store.reload()
        return (RemoteConfigComparisonViewModel(first, second, store: store), service)
    }

    private static let templates = ["1": Fixtures.template("a"), "2": Fixtures.template("b"), "3": Fixtures.template("c")]

    // MARK: - Comparison

    func testAlwaysFromOlderToNewer() async throws {
        for (first, second) in [(v1, v3), (v3, v1)] {
            let (sut, service) = try await makeSUT(first, second, templates: Self.templates)
            await sut.load()
            XCTAssertEqual([sut.uiState.older.number, sut.uiState.newer.number], ["1", "3"])
            let change = try XCTUnwrap(sut.uiState.visible.parameters.first)
            XCTAssertEqual(RemoteConfigChangeCopy.line(change), "Default: a → c")
            XCTAssertEqual(Set(service.snapshotRequests), ["1", "3"], "The ones in between aren't read")
        }
    }

    func testNumbersCompareAsNumbers() {
        let state = RemoteConfigComparisonUiState(RemoteConfigVersionInfo(number: "10"), RemoteConfigVersionInfo(number: "9"))
        XCTAssertEqual(state.older.number, "9")
    }

    func testAValueChangedBackIsNoDifference() async throws {
        let (sut, _) = try await makeSUT(v1, v3, templates: ["1": Fixtures.template("a"), "2": Fixtures.template("b"), "3": Fixtures.template("a")])
        await sut.load()
        XCTAssertEqual(sut.uiState.content, .noChanges)
    }

    func testSearch() async throws {
        let (sut, _) = try await makeSUT(v1, v3, templates: Self.templates)
        await sut.load()
        sut.setQuery("zzz")
        XCTAssertTrue(sut.uiState.visible.isEmpty)
        sut.setQuery("P")
        XCTAssertEqual(sut.uiState.visible.parameters.map(\.name), ["p"])
    }

    // MARK: - One side failed

    func testOneSideFailedNamesItAndRetriesOnlyThat() async throws {
        let (sut, service) = try await makeSUT(v1, v3, templates: Self.templates, errors: ["1": Fixtures.httpError(500)])
        await sut.load()
        guard case .side(let failed, let loaded, _)? = sut.uiState.failure else { return XCTFail("One side") }
        XCTAssertEqual([failed.number, loaded.number], ["1", "3"])

        service.snapshotErrors = [:]
        await sut.retry()
        XCTAssertNil(sut.uiState.failure)
        XCTAssertNotNil(sut.uiState.diff)
    }

    func testAnExpiredSideCanBeReplaced() async throws {
        let (sut, _) = try await makeSUT(v1, v3, templates: Self.templates, errors: ["1": RemoteConfigHistoryError.versionExpired("1")])
        await sut.load()
        guard case .side(_, _, let failure)? = sut.uiState.failure else { return XCTFail("One side") }
        XCTAssertEqual(failure.reason, .versionExpired("1"))
        XCTAssertEqual(sut.store.versions.map(\.number), ["3", "2"])

        let before = sut.uiState.pair
        sut.replaceFailedSide(with: RemoteConfigVersionInfo(number: "2"))
        XCTAssertNotEqual(sut.uiState.pair, before, "Loads again")
        await sut.load()
        XCTAssertEqual([sut.uiState.older.number, sut.uiState.newer.number], ["2", "3"])
        XCTAssertNotNil(sut.uiState.diff)
    }

    func testBothSidesFailed() async throws {
        let (sut, _) = try await makeSUT(v1, v3, errors: ["1": Fixtures.httpError(429), "3": Fixtures.httpError(429)])
        await sut.load()
        guard case .both(let failure)? = sut.uiState.failure else { return XCTFail("Both") }
        XCTAssertEqual(failure.reason, .rateLimited)
    }

    // MARK: - Choosing two versions

    func testChoosingExactlyTwo() async throws {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([3, 2, 1])])
        let list = RemoteConfigHistoryViewModel(store: Fixtures.store(service, analytics: analytics), analytics: analytics)
        await list.loadIfNeeded()
        let versions = list.uiState.versions
        list.toggleSelection(versions[0])
        XCTAssertNil(list.uiState.selection, "Not choosing")

        list.setComparing(true)
        XCTAssertNil(list.uiState.comparison)
        list.toggleSelection(versions[0])
        XCTAssertNil(list.uiState.comparison)
        list.toggleSelection(versions[2])
        XCTAssertEqual(list.uiState.comparison?.older.number, "1")
        XCTAssertEqual(list.uiState.comparison?.newer.number, "3")

        list.toggleSelection(versions[1])
        XCTAssertEqual(list.uiState.selection?.map(\.number), ["1", "2"], "The first one leaves")
        list.toggleSelection(versions[1])
        XCTAssertEqual(list.uiState.selection?.map(\.number), ["1"])

        service.snapshotErrors = ["1": RemoteConfigHistoryError.versionExpired("1")]
        _ = try? await list.store.snapshot(of: versions[2])
        XCTAssertEqual(list.uiState.selection, [], "An expired one can't be compared")
        list.setComparing(false)
        XCTAssertFalse(list.uiState.isComparing)
        XCTAssertTrue(list.uiState.canCompare)
    }

    // MARK: - Newer and older

    func testNewerAndOlderVersion() async throws {
        let service = StubRemoteConfigHistory(pages: [Fixtures.versions([9, 7]), Fixtures.versions([4])])
        let store = Fixtures.store(service, analytics: analytics)
        try await store.reload()
        let sut = RemoteConfigVersionDetailViewModel(version: store.versions[0], store: store, analytics: analytics)
        sut.showNewer()
        XCTAssertEqual(sut.uiState.version.number, "9", "The current one")
        await sut.showOlder()
        XCTAssertEqual(sut.uiState.version.number, "7", "Across a gap")
        service.pageErrors = [1: Fixtures.httpError(500)]
        await sut.showOlder()
        XCTAssertEqual(sut.uiState.version.number, "7")
        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertFalse(sut.uiState.isFindingOlder)
        service.pageErrors = [:]
        await sut.showOlder()
        XCTAssertEqual(sut.uiState.version.number, "4", "From the next page")
        sut.showNewer()
        XCTAssertEqual(sut.uiState.version.number, "7")
    }

    // MARK: - One line per change

    func testLines() throws {
        let old = """
        {"conditions": [{"name": "Beta", "expression": "true"}], "parameters": {
          "gone": {"defaultValue": {"value": "Winter sale"}}, "moves": {"defaultValue": {"value": "1"}},
          "json": {"valueType": "JSON", "defaultValue": {"value": "[1,2]"}}, "same": {"valueType": "JSON", "defaultValue": {"value": "[1, 2]"}},
          "cond": {"defaultValue": {"value": "1"}}}}
        """
        let long = "[" + (1...60).map(String.init).joined(separator: ",") + "]"
        let new = """
        {"conditions": [{"name": "Beta", "expression": "false"}], "parameters": {
          "added": {"defaultValue": {"useInAppDefault": true}}, "json": {"valueType": "JSON", "defaultValue": {"value": "\(long)"}},
          "same": {"valueType": "JSON", "defaultValue": {"value": "[1,2]"}},
          "cond": {"defaultValue": {"value": "1"}, "conditionalValues": {"Beta": {"value": "2"}}}},
         "parameterGroups": {"Tracking": {"parameters": {"moves": {"defaultValue": {"value": "1"}}}}}}
        """
        let diff = RemoteConfigDiffer.diff(from: try RemoteConfigSnapshot(info: v1, data: Data(old.utf8)),
                                           to: try RemoteConfigSnapshot(info: v3, data: Data(new.utf8)))
        let lines = Dictionary(uniqueKeysWithValues: diff.parameters.map { ($0.name, RemoteConfigChangeCopy.line($0)) })
        XCTAssertEqual(lines["gone"], "Default was: Winter sale")
        XCTAssertEqual(lines["moves"], "No group → Tracking")
        XCTAssertEqual(lines["added"], "Default: (in-app default)")
        XCTAssertEqual(lines["cond"], "Beta: No value → 2")
        XCTAssertEqual(lines["same"], "Default: Formatting only")
        XCTAssertTrue(try XCTUnwrap(lines["json"]).hasPrefix("Default: JSON · +"))
        XCTAssertEqual(diff.conditions.map(RemoteConfigChangeCopy.line), ["Expression"])
    }
}
