import XCTest
@testable import StackConnect

/// `GooglePlayVersionCodesSeenCache` (plan `today.md` §14 item 8): Google
/// Play tracks have no timestamps, so each versionCode is dated by the syncs
/// around its first appearance.
final class GooglePlayVersionCodesSeenCacheTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func summary(_ track: String, _ codes: [String], name: String? = nil) -> GooglePlayReleaseSummaryModel {
        GooglePlayReleaseSummaryModel(track: track, name: name, lifecycleState: .published, versionCodes: codes)
    }

    private func update(_ previous: GooglePlayVersionCodesSeenCache?, _ summaries: [GooglePlayReleaseSummaryModel],
                        at date: Date) -> GooglePlayVersionCodesSeenCache {
        .updated(previous, summaries: summaries, accountId: "play", packageName: "com.a", checkedAt: date)
    }

    func testTheFirstRecordIsABaseline() {
        let record = update(nil, [summary("production", ["10"]), summary("internal", ["11"])], at: t0)

        XCTAssertEqual(record.tracks["production"]?.first?.isBaseline, true)
        XCTAssertEqual(record.tracks["internal"]?.first?.isBaseline, true)
        XCTAssertNil(record.tracks["internal"]?.first?.notSeenAt)
        XCTAssertTrue(record.newSightings.isEmpty)
        XCTAssertEqual(record.lastCheckedAt, t0)
    }

    func testANewVersionCodeIsFirstSeenNowAndAbsentAtThePreviousCheck() throws {
        let first = update(nil, [summary("internal", ["11"])], at: t0)
        let later = t0.addingTimeInterval(900)

        let record = update(first, [summary("internal", ["12"], name: "2.0.0 (12)")], at: later)

        let new = try XCTUnwrap(record.newSightings.first)
        XCTAssertEqual(new.sighting.versionCode, "12")
        XCTAssertEqual(new.sighting.firstSeenAt, later)
        XCTAssertEqual(new.sighting.notSeenAt, t0)
        XCTAssertEqual(new.sighting.versionName, "2.0.0")
        XCTAssertEqual(record.tracks["internal"]?.map(\.versionCode), ["12", "11"], "newest first, older kept")
    }

    func testAKnownVersionCodeKeepsItsFirstSighting() {
        let first = update(nil, [summary("internal", ["11"])], at: t0)
        let second = update(first, [summary("internal", ["12"])], at: t0.addingTimeInterval(600))

        let third = update(second, [summary("internal", ["12"])], at: t0.addingTimeInterval(1200))

        XCTAssertEqual(third.newSightings.first?.sighting.firstSeenAt, t0.addingTimeInterval(600))
        XCTAssertEqual(third.lastCheckedAt, t0.addingTimeInterval(1200))
    }

    func testAPromotionToAnotherTrackIsTheSameBuild() {
        let first = update(nil, [summary("production", ["10"])], at: t0)
        let uploaded = update(first, [summary("internal", ["12"])], at: t0.addingTimeInterval(600))

        let promoted = update(uploaded, [summary("internal", ["12"]), summary("production", ["12"])], at: t0.addingTimeInterval(7200))

        XCTAssertEqual(promoted.newSightings.count, 1)
        XCTAssertEqual(promoted.newSightings.first?.track, "internal", "where it appeared first")
    }

    func testTracksTheRefreshDidNotReadKeepTheirSightings() {
        let first = update(nil, [summary("production", ["10"]), summary("internal", ["11"])], at: t0)

        let record = update(first, [summary("internal", ["12"])], at: t0.addingTimeInterval(600))

        XCTAssertEqual(record.tracks["production"]?.map(\.versionCode), ["10"])
    }

    func testSightingsAreCappedPerTrack() {
        var record = update(nil, [summary("internal", ["1"])], at: t0)
        for index in 2...30 {
            record = update(record, [summary("internal", ["\(index)"])], at: t0.addingTimeInterval(Double(index) * 60))
        }

        XCTAssertEqual(record.tracks["internal"]?.count, GooglePlayVersionCodesSeenCache.limitPerTrack)
        XCTAssertEqual(record.tracks["internal"]?.first?.versionCode, "30")
    }
}
