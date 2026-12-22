import APIProviderFirebase
import XCTest
@testable import StackConnect

/// The fake data covers what the history shows, read through the real
/// provider and service.
@MainActor
final class FakeRemoteConfigHistoryTests: XCTestCase {

    private var service: RemoteConfigHistoryService!
    private var provider: APIProviderFirebase!

    override func setUp() async throws {
        try await super.setUp()
        try use(projectId: FakeFirebaseCatalog.trailhead.projectId)
    }

    override func tearDown() async throws {
        service = nil
        provider = nil
        try await super.tearDown()
    }

    private func use(projectId: String) throws {
        let credentials: FirebaseCredentials = try XCTUnwrap(
            RemoteConfigHistoryFixtures.keychain().object(forKey: "credentials.\(FakeDataSeeder.AccountID.northwindFirebase)")
        )
        let server = FakeFirebaseServer(clock: FakeClock(now: Date()))
        provider = try XCTUnwrap(FakeFirebaseProviderFactory(server: server).makeProvider(serviceAccountJSON: credentials.serviceAccountJSON))
        service = RemoteConfigHistoryService(provider: provider, projectId: projectId)
    }

    private func diff(_ old: Int, _ new: Int) async throws -> RemoteConfigDiff {
        RemoteConfigDiffer.diff(from: try await service.snapshot(of: RemoteConfigVersionInfo(number: String(old))),
                                to: try await service.snapshot(of: RemoteConfigVersionInfo(number: String(new))))
    }

    func testTrailheadCoversEveryKindOfVersion() async throws {
        let page = try await service.versions(pageToken: nil)
        XCTAssertEqual(page.versions.map(\.number), ["47", "46", "45", "44", "43", "42", "41"])
        XCTAssertNil(page.nextPageToken)
        XCTAssertEqual(page.versions[2].rollbackSource, "43")
        XCTAssertTrue(page.versions[3].isForced)
        guard case .serviceAccount? = page.versions[1].author else { return XCTFail("#46 is a service account's") }

        let latest = try await diff(46, 47)
        XCTAssertEqual(latest.parameters.map { "\($0.name) \($0.kind.rawValue)" }, [
            "gps_interval_seconds moved", "legacy_banner_text removed", "map_style_config changed", "min_supported_version changed",
            "offline_maps_v2_enabled added", "shade_forecast_enabled changed"
        ])
        XCTAssertEqual(latest.conditionOrder?.moved, [.init(name: "Beta testers", from: 3, to: 2)])
        XCTAssertEqual(latest.conditionOrder?.affectedParameters, ["welcome_message"])
        XCTAssertEqual(latest.changedConditionCount, 1)

        let formatting = try await diff(42, 43)
        XCTAssertTrue(formatting.parameters.flatMap(\.fields).contains {
            if case .value(let change) = $0 { change.text == .formattingOnly } else { false }
        })
        let republish = try await diff(41, 42)
        XCTAssertTrue(republish.isEmpty)
        XCTAssertFalse(republish.hasUnrecognizedChanges)
        let rollback = try await diff(43, 45)
        XCTAssertTrue(rollback.isEmpty, "The rollback has #43's content")
        let forced = try await diff(44, 45)
        XCTAssertEqual(forced.parameters.map(\.name), ["paywall_variant"])
    }

    func testMosaicHasAnUnknownFieldAndAnExpiredBase() async throws {
        try use(projectId: FakeFirebaseCatalog.mosaic.projectId)
        let unknown = try await diff(110, 111)
        XCTAssertTrue(unknown.hasUnrecognizedChanges)
        do {
            _ = try await diff(109, 110)
            XCTFail("#109 is listed but gone")
        } catch {
            XCTAssertEqual(error as? RemoteConfigHistoryError, .versionExpired("109"))
        }
    }

    func testTheFakeServerPages() async throws {
        let api = FirebaseAPI.v1.remoteConfig(projectId: FakeFirebaseCatalog.trailhead.projectId)
        let first = try await provider.request(api.listVersions(pageSize: 3))
        XCTAssertEqual(first.versions?.compactMap(\.versionNumber), ["47", "46", "45"])
        let second = try await provider.request(api.listVersions(pageSize: 3, pageToken: first.nextPageToken))
        XCTAssertEqual(second.versions?.compactMap(\.versionNumber), ["44", "43", "42"])
        let ending = try await provider.request(api.listVersions(pageSize: 2, endVersionNumber: "42"))
        XCTAssertEqual(ending.versions?.compactMap(\.versionNumber), ["42", "41"])
        XCTAssertNil(ending.nextPageToken)
    }

    func testAPublishAddsAVersionWithItsContent() async throws {
        let api = FirebaseAPI.v1.remoteConfig(projectId: FakeFirebaseCatalog.trailhead.projectId)
        var (template, headers) = try await provider.requestWithHeaders(api.get())
        template.parameters?["new_flag"] = RemoteConfigParameter(defaultValue: .init(value: "true"))
        _ = try await provider.request(api.put(template, etag: headers["ETag"] as? String ?? ""))

        let page = try await service.versions(pageToken: nil)
        XCTAssertEqual(page.versions.first?.number, "48")
        let published = try await diff(47, 48)
        XCTAssertEqual(published.parameters.map(\.name), ["new_flag"])
    }
}
