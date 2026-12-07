import XCTest
@testable import StackConnect

/// Growth shared models survive a JSON round trip, and keep their stable keys.
final class GrowthModelsCodableTests: XCTestCase {

    private func roundTrip<T: Codable & Equatable>(_ value: T, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(T.self, from: data), value, file: file, line: line)
    }

    func testStorageKeysAreStableAndUnique() {
        XCTAssertEqual(GrowthProject.storageKey, "growth.project")
        XCTAssertEqual(GrowthFlag.storageKey, "growth.flag")
        XCTAssertEqual(Audience.storageKey, "growth.audience")
        XCTAssertEqual(MetricSeries.storageKey, "growth.metric")
        let keys = NormalizedRecordTypes.all.map { $0.storageKey }
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertTrue(NormalizedRecordTypes.type(forStorageKey: "growth.flag") is GrowthFlag.Type)
        XCTAssertNil(NormalizedRecordTypes.type(forStorageKey: "GrowthFlag"))
    }

    func testRecordOriginCodingKeys() throws {
        let origin = RecordOrigin(accountId: "acc", provider: .firebase, externalId: "proj")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(origin)) as? [String: String]
        XCTAssertEqual(json, ["accountId": "acc", "provider": "firebase", "externalId": "proj"])
        XCTAssertEqual(origin.qualifiedId, "acc.proj")
        try roundTrip(origin)
    }

    func testGrowthProjectRoundTrip() throws {
        var project = NormalizedFixtures.project(account: "acc")
        project.details = .firebase(
            projectNumber: "123",
            state: "ACTIVE",
            hostingSite: "site",
            storageBucket: nil,
            realtimeDatabaseInstance: nil,
            locationId: "us-central"
        )
        try roundTrip(project)
        XCTAssertEqual(project.id, "acc.project-1")
    }

    func testUnknownAppPlatformDecodesAsUnknown() throws {
        let json = #"{"externalId":"x","name":"X","platform":"WATCH"}"#
        let app = try JSONDecoder().decode(GrowthApp.self, from: Data(json.utf8))
        XCTAssertEqual(app.platform, .unknown)
    }

    func testGrowthFlagRoundTripWithEveryValueKind() throws {
        var flag = NormalizedFixtures.flag(account: "acc", key: "new_home")
        flag.valueType = .json
        flag.defaultValue = .json(#"{"a":1}"#)
        flag.variants = [
            FlagVariant(key: "on", name: "On", value: .bool(true)),
            FlagVariant(key: "text", name: nil, value: .string("hi")),
            FlagVariant(key: "num", name: nil, value: .number(1.5)),
            FlagVariant(key: "none", name: nil, value: nil)
        ]
        flag.rules = [FlagRule(audienceId: "acc.project-1.beta", variantKey: "on", rolloutFraction: 0.25)]
        flag.kind = .experiment
        flag.updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try roundTrip(flag)
    }

    func testAudienceRoundTrip() throws {
        var audience = NormalizedFixtures.audience(account: "acc")
        audience.size = 42
        try roundTrip(audience)
    }

    func testMetricSeriesRoundTripWithEveryMetric() throws {
        for metric: GrowthMetric in [.activeUsers, .newUsers, .sessions, .events(name: "purchase"), .revenue] {
            var series = NormalizedFixtures.series(account: "acc")
            series.metric = metric
            for interval: MetricInterval in [.day, .week, .month] {
                series.interval = interval
                try roundTrip(series)
            }
        }
    }
}
