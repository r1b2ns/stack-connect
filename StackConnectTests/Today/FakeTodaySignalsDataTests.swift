#if DEBUG
import XCTest
import APIProviderFirebase
import StackCore
@testable import StackConnect

/// The fake data mode's attention signals (`FakeTodaySignalsCatalog`), what
/// Today's phase 5 UI tests rely on: a certificate expiring in 9 days with
/// two profiles, a crash spike on Trailhead iOS 4.2.0, a 1-star review
/// during it, linked to the spike by bundle ID / package name.
@MainActor
final class FakeTodaySignalsDataTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_800_000_000))

    private func northwind(signals: Bool) throws -> FakeAppStoreConnectTeam {
        try XCTUnwrap(FakeAppStoreConnectCatalog.makeTeams(clock: clock, includesTodaySignals: signals)
            .first { $0.issuerId == FakeAppStoreConnectCatalog.northwindIssuerId })
    }

    func testACertificateExpiresInNineDaysWithTwoProfiles() throws {
        let team = try northwind(signals: true)
        let snapshot = AppleSigningAssetsSnapshot(
            accountId: FakeDataSeeder.AccountID.northwindAppStore,
            certificates: team.state.read { $0.certificates }.map(AppleAccountConnection.mapCertificateInfo),
            profiles: team.state.read { $0.profiles }.map(AppleAccountConnection.mapProvisioningProfileInfo),
            fetchedAt: clock.now, attemptedAt: clock.now
        )

        let cards = CertificatesTodayProvider.cards(snapshot: snapshot, now: clock.now, calendar: Calendar(identifier: .gregorian))
        let item = cards.compactMap { card -> TodayCertificateExpiry? in
            guard case .certificateExpiry(let item) = card.content else { return nil }
            return item.certificate.id == FakeTodaySignalsCatalog.certificateId ? item : nil
        }.first

        XCTAssertEqual(item?.daysLeft, 9)
        XCTAssertEqual(item?.dependentProfileNames, ["Trailhead CI Ad Hoc", "Trailhead CI App Store"])
        XCTAssertEqual(cards.sorted { $0.priority > $1.priority }.first?.id,
                       "today.certificate.\(FakeDataSeeder.AccountID.northwindAppStore).\(FakeTodaySignalsCatalog.certificateId).30d",
                       "The 9-day certificate comes first")
    }

    func testTheSignalsExistOnlyWithToday() throws {
        let team = try northwind(signals: false)
        XCTAssertFalse(team.state.read { $0.certificates }.contains { $0.id == FakeTodaySignalsCatalog.certificateId })
        XCTAssertFalse(team.state.read { $0.reviews[FakeAppStoreConnectCatalog.trailhead.id] ?? [] }
            .contains { $0.id == FakeTodaySignalsCatalog.reviewId })
    }

    func testTrailheadIOS420IsACrashSpike() throws {
        let request = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AnalyticsVersionStabilityQuery.request)) as? [String: Any] ?? [:]
        let body = FakeTodaySignalsCatalog.versionStabilityReport(request, projectId: FakeFirebaseCatalog.trailhead.projectId)
        let report = try JSONDecoder().decode(RunReportResponse.self, from: JSONSerialization.data(withJSONObject: body))

        let stability = AnalyticsVersionStabilityMapper.stability(report, fetchedAt: clock.now)
        let spikes = CrashSpikeDetector.spikes(in: stability)

        XCTAssertEqual(spikes.map(\.appVersion), [FakeTodaySignalsCatalog.spikeVersion])
        XCTAssertEqual(spikes.first?.platform, "iOS")
        XCTAssertEqual(try XCTUnwrap(spikes.first?.ratio), 3, accuracy: 0.01)
        let mosaic = FakeTodaySignalsCatalog.versionStabilityReport(request, projectId: FakeFirebaseCatalog.mosaic.projectId)
        let healthy = AnalyticsVersionStabilityMapper.stability(
            try JSONDecoder().decode(RunReportResponse.self, from: JSONSerialization.data(withJSONObject: mosaic)), fetchedAt: clock.now)
        XCTAssertTrue(CrashSpikeDetector.spikes(in: healthy).isEmpty, "Mosaic is healthy")
    }

    func testTheReviewDuringTheSpikeIsLinked() throws {
        let team = try northwind(signals: true)
        let trailhead = FakeAppStoreConnectCatalog.trailhead
        let review = try XCTUnwrap(team.state.read { $0.reviews[trailhead.id] ?? [] }.first { $0.id == FakeTodaySignalsCatalog.reviewId })
        XCTAssertEqual(review.rating, 1)
        XCTAssertNil(review.response)

        // The Firebase project's apps, as the Growth sync stores them: their
        // bundle ID / package name reach the store apps.
        let firebase = FakeFirebaseCatalog.trailhead
        let growth = GrowthProject(
            origin: RecordOrigin(accountId: FakeDataSeeder.AccountID.northwindFirebase, provider: .firebase, externalId: firebase.projectId),
            name: firebase.displayName,
            apps: firebase.apps.map { app in
                GrowthApp(externalId: app.appId, name: app.displayName,
                          platform: GrowthAppPlatform(rawValue: app.platform.rawValue) ?? .unknown, identifier: app.identifier)
            },
            region: nil, details: nil
        )
        let appStoreApp = AppModel(id: trailhead.id, name: trailhead.name, bundleId: trailhead.bundleId, platform: "IOS",
                                   accountId: FakeDataSeeder.AccountID.northwindAppStore)
        let links = FirebaseTodayProvider.storeAppLinks(growthProjects: [growth], appStoreApps: [appStoreApp])
        let id = FirebaseAnalyticsWidgetProject.id(accountId: FakeDataSeeder.AccountID.northwindFirebase,
                                                   projectId: FakeFirebaseCatalog.trailhead.projectId)
        XCTAssertEqual(links[id]?.appIds(forPlatform: "iOS"), [trailhead.id])
        XCTAssertTrue(links[id]?.appIds(forPlatform: "Android").contains(FakeGooglePlayCatalog.trailhead.packageName) == true)
    }
}
#endif
