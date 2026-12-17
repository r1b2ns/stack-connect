import XCTest
@testable import StackConnect

/// Expirations (plan `now-tab.md` §6.2, D9): certificates and provisioning
/// profiles that expire within 30 days or expired less than 30 days ago,
/// soonest first; certificates open their detail, profiles theirs. Account
/// agreements are left out (Q11 default).
@MainActor
final class NowExpirationsTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
    }

    private func days(_ value: Double) -> Date { F.now.addingTimeInterval(value * 86_400) }

    private func certificate(_ id: String, expiresInDays: Double) -> CertificateModel {
        CertificateModel(id: id, displayName: "Apple Distribution (\(id))", name: "Apple Distribution",
                         certificateType: "DISTRIBUTION", platform: "IOS", serialNumber: nil,
                         expirationDate: days(expiresInDays), isActivated: true)
    }

    private func profile(_ name: String, expiresInDays: Double, state: String = "ACTIVE") -> ProvisioningProfileModel {
        ProvisioningProfileModel(id: "p.\(name)", name: name, profileType: "IOS_APP_STORE", profileState: state, platform: "IOS",
                                 uuid: nil, bundleId: nil, createdDate: nil, expirationDate: days(expiresInDays))
    }

    private func snapshot(_ certificates: [CertificateModel], _ profiles: [ProvisioningProfileModel],
                          accountId: String = "asc") -> AppleSigningAssetsSnapshot {
        AppleSigningAssetsSnapshot(accountId: accountId, certificates: certificates, profiles: profiles, fetchedAt: F.now, attemptedAt: F.now)
    }

    // MARK: Reader

    func testInTheWindowSoonestFirstWithTheirDetails() throws {
        let rows = NowExpirationsReader.rows([snapshot(
            [certificate("soon", expiresInDays: 6.2), certificate("later", expiresInDays: 200), certificate("old", expiresInDays: -90),
             certificate("expired", expiresInDays: -2.2)],
            [profile("Orbit AppStore", expiresInDays: 21.2), profile("Far", expiresInDays: 60)]
        )], now: F.now, calendar: calendar)

        XCTAssertEqual(rows.map(\.id), ["expiration.certificate.asc.expired", "expiration.certificate.asc.soon",
                                        "expiration.profile.asc.p.Orbit AppStore"])
        guard case .expiration(let expired) = rows[0].content, case .expiration(let soon) = rows[1].content else {
            return XCTFail("Expected expiration rows")
        }
        XCTAssertTrue(expired.isExpired)
        XCTAssertEqual(expired.daysLeft, -2)
        XCTAssertEqual(soon.daysLeft, 6)
        XCTAssertTrue(soon.isUrgent)
        XCTAssertEqual(rows[1].destination, .certificate(certificate("soon", expiresInDays: 6.2), accountId: "asc"))
        XCTAssertEqual(rows[2].destination, .profile(profile("Orbit AppStore", expiresInDays: 21.2), accountId: "asc"))
        for row in rows {
            XCTAssertNotEqual(row.destination, .none, row.id)
            XCTAssertEqual(row.accountId, "asc", row.id)
        }
    }

    func testACertificateCountsTheProfilesThatDependOnIt() throws {
        let shared = certificate("c", expiresInDays: 10)
        let rows = NowExpirationsReader.rows([snapshot([shared], [profile("Same day", expiresInDays: 10)])], now: F.now, calendar: calendar)

        guard case .expiration(let item)? = rows.first?.content, case .certificate(_, let dependents) = item.asset else {
            return XCTFail("Expected the certificate first")
        }
        XCTAssertEqual(dependents, 1)
    }

    func testTheSameCertificateOfTwoAccountsShowsOnce() {
        let rows = NowExpirationsReader.rows([snapshot([certificate("c", expiresInDays: 3)], [], accountId: "a1"),
                                              snapshot([certificate("c", expiresInDays: 3)], [], accountId: "a2")],
                                             now: F.now, calendar: calendar)
        XCTAssertEqual(rows.map(\.id), ["expiration.certificate.a1.c"])
    }

    func testTheReaderReadsEveryAppStoreConnectAccountsSigningSnapshot() async throws {
        let account = F.account("asc")
        try await storage.save(account, id: account.id)
        let stored = snapshot([certificate("c", expiresInDays: 3)], [])
        try await storage.save(stored, id: stored.storageId)

        let rows = await NowExpirationsReader(storage: storage, calendar: calendar)
            .rows(context: TodayContext(now: F.now, accounts: [account.id: account]))

        XCTAssertEqual(rows.map(\.id), ["expiration.certificate.asc.c"])
    }

    // MARK: Now, gallery, routes

    func testOnNowARowOpensItsDetailAndIsTracked() async throws {
        var data = NowWidgetData(connectedProviders: [.apple])
        data.expirations = NowExpirationsReader.rows([snapshot([], [profile("P", expiresInDays: 5)])], now: F.now, calendar: calendar)
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .expirations)]), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        let widget = try XCTUnwrap(sut.uiState.widgets.first)

        guard case .profile = sut.open(try XCTUnwrap(widget.body.rows.first), in: widget.kind) else { return XCTFail("Expected the profile") }
        XCTAssertEqual(sut.openHeader(widget), .nowWidgetList(.expirations, newSince: nil))
        XCTAssertEqual(analytics.actions(of: .nowWidgetTap).first?.parameters[AnalyticsParameterKey.destination], .string("profile_detail"))
    }

    func testWithoutAppStoreConnectTheGalleryOffersToConnectIt() throws {
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.googlePlay]))
        let entry = try XCTUnwrap(sections.first { $0.group == .stores }?.entries.first { $0.kind == .expirations })
        XCTAssertEqual(entry.action, .connect)
        XCTAssertEqual(entry.connect?.wizardEntry, .kind(.provider(.apple)))
    }

    func testAProfileOpensItsDetail() async throws {
        try await storage.save(F.account("asc"), id: "asc")
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })

        coordinator.open(.profile(profile("P", expiresInDays: 5), accountId: "asc"), storage: storage)
        for _ in 0..<100 where routes.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }

        guard case .profileDetail(let opened, let account)? = routes.first else { return XCTFail("Expected the profile, got \(routes)") }
        XCTAssertEqual(opened.name, "P")
        XCTAssertEqual(account.id, "asc")
    }
}
