import XCTest
@testable import StackConnect

/// Certificates in the sync and their Today card (plan `today.md` phase 5):
/// the signing step stores them light (throttled, a failure keeps the data,
/// removed by the cascade), the dependency rule, and the Needs attention
/// card's rules (window, expired but referenced, dedupe).
@MainActor
final class TodayCertificatesTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private let now = TodayFixtures.now
    private let account = AccountModel(id: "asc", name: "Northwind", providerType: .apple)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        try await storage.save(account, id: account.id)
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    // MARK: Fixtures

    private func days(_ value: Double) -> Date { now.addingTimeInterval(value * 86_400) }

    private func certificate(_ id: String, type: String = "DISTRIBUTION", expiresInDays: Double?) -> CertificateModel {
        CertificateModel(id: id, displayName: "Apple Distribution: Northwind (\(id))", name: "Apple Distribution: Northwind",
                         certificateType: type, platform: "IOS", serialNumber: nil,
                         expirationDate: expiresInDays.map(days), isActivated: true)
    }

    private func profile(_ name: String, type: String = "IOS_APP_STORE", state: String = "ACTIVE", expiresInDays: Double) -> ProvisioningProfileModel {
        ProvisioningProfileModel(id: "p.\(name)", name: name, profileType: type, profileState: state, platform: "IOS",
                                 uuid: nil, bundleId: nil, createdDate: nil, expirationDate: days(expiresInDays))
    }

    private func snapshot(_ certificates: [CertificateModel], _ profiles: [ProvisioningProfileModel], accountId: String = "asc") -> AppleSigningAssetsSnapshot {
        AppleSigningAssetsSnapshot(accountId: accountId, certificates: certificates, profiles: profiles, fetchedAt: now, attemptedAt: now)
    }

    private func stored() async throws -> AppleSigningAssetsSnapshot? {
        try await storage.fetch(AppleSigningAssetsSnapshot.self, id: AppleSigningAssetsSnapshot.storageId(accountId: account.id))
    }

    private func makeSync(_ fetcher: SpySigningFetcher, at date: Date) -> AppleSigningAssetsSync {
        AppleSigningAssetsSync(accountId: account.id, fetcher: fetcher, storage: storage, now: { date })
    }

    // MARK: Sync: store, throttle, failure

    func testTheSyncStoresTheCertificatesAndProfiles() async throws {
        let fetcher = SpySigningFetcher(certificates: [certificate("c1", expiresInDays: 9)], profiles: [profile("A", expiresInDays: 9)])

        let outcome = await makeSync(fetcher, at: now).run()

        XCTAssertEqual(outcome, .stored(certificates: 1, profiles: 1))
        let snapshot = try await stored()
        XCTAssertEqual(snapshot?.certificates.map(\.id), ["c1"])
        XCTAssertEqual(snapshot?.profiles.map(\.name), ["A"])
        XCTAssertEqual(snapshot?.fetchedAt, now)
    }

    func testTheSyncReadsAtMostEverySixHours() async throws {
        let fetcher = SpySigningFetcher(certificates: [certificate("c1", expiresInDays: 9)], profiles: [])
        await makeSync(fetcher, at: now).run()

        let throttled = await makeSync(fetcher, at: now.addingTimeInterval(5 * 3600)).run()
        XCTAssertEqual(throttled, .throttled)
        XCTAssertEqual(fetcher.calls, 1, "No call within 6 h")

        fetcher.certificates = []
        let later = await makeSync(fetcher, at: now.addingTimeInterval(6 * 3600 + 1)).run()
        XCTAssertEqual(later, .stored(certificates: 0, profiles: 0))
        XCTAssertEqual(fetcher.calls, 2)
    }

    func testAFailureKeepsThePreviousDataAndCountsAsAnAttempt() async throws {
        let fetcher = SpySigningFetcher(certificates: [certificate("c1", expiresInDays: 9)], profiles: [profile("A", expiresInDays: 9)])
        await makeSync(fetcher, at: now).run()

        fetcher.error = URLError(.notConnectedToInternet)
        let failedAt = now.addingTimeInterval(7 * 3600)
        let outcome = await makeSync(fetcher, at: failedAt).run()

        XCTAssertEqual(outcome, .failed)
        let snapshot = try await stored()
        XCTAssertEqual(snapshot?.certificates.map(\.id), ["c1"], "Kept")
        XCTAssertEqual(snapshot?.profiles.map(\.name), ["A"], "Kept")
        XCTAssertEqual(snapshot?.fetchedAt, now, "The last success")
        XCTAssertEqual(snapshot?.attemptedAt, failedAt)
        let retry = await makeSync(fetcher, at: failedAt.addingTimeInterval(3600)).run()
        XCTAssertEqual(retry, .throttled, "A failing account is not asked at every sync")
    }

    func testNothingIsWrittenOnceTheAccountIsGone() async throws {
        try await storage.delete(AccountModel.self, id: account.id)
        let fetcher = SpySigningFetcher(certificates: [certificate("c1", expiresInDays: 9)], profiles: [])

        await makeSync(fetcher, at: now).run()

        let snapshot = try await stored()
        XCTAssertNil(snapshot)
    }

    // MARK: Sync: inside the account leg

    private func makeSyncService(flags: FeatureFlags, connection: MockAppleAccountSyncing) -> SyncService {
        let keychain = MockKeyStorable()
        keychain.setObject(AppleCredentials(issuerID: "I", privateKeyID: "K", privateKey: "P"), forKey: "credentials.\(account.id)")
        return SyncService(
            storage: storage,
            keychain: keychain,
            appleConnectionFactory: { _ in connection },
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            deliveryTargets: NoDeliveryTargets(),
            featureFlags: flags
        )
    }

    func testTheAppStoreLegStoresTheCertificatesWhileTodayIsOn() async throws {
        let connection = MockAppleAccountSyncing()
        connection.certificates = [certificate("c1", expiresInDays: 9)]

        let sync = makeSyncService(flags: .testing([.today: true]), connection: connection)
        await sync.syncAll().value

        XCTAssertEqual(sync.state.lastRunFailedAccountCount, 0, "The leg succeeded")
        XCTAssertEqual(connection.validateCredentialsCount, 1, "The leg ran")
        XCTAssertEqual(connection.fetchedCertificatesCount, 1, "The signing step ran")
        let snapshot = try await stored()
        XCTAssertEqual(snapshot?.certificates.map(\.id), ["c1"])
    }

    func testTheAppStoreLegReadsNoCertificateWhileTodayIsOff() async throws {
        let connection = MockAppleAccountSyncing()
        connection.certificates = [certificate("c1", expiresInDays: 9)]

        let sync = makeSyncService(flags: .testing([.today: false]), connection: connection)
        await sync.syncAll().value

        XCTAssertEqual(connection.validateCredentialsCount, 1, "The leg ran")
        XCTAssertEqual(connection.fetchedCertificatesCount, 0)
        let snapshot = try await stored()
        XCTAssertNil(snapshot)
    }

    func testASigningFailureNeverFailsTheAccountLeg() async throws {
        let connection = MockAppleAccountSyncing()
        connection.signingError = URLError(.timedOut)
        let sync = makeSyncService(flags: .testing([.today: true]), connection: connection)

        await sync.syncAll().value

        XCTAssertEqual(connection.fetchedCertificatesCount, 1, "The signing step ran")
        XCTAssertEqual(sync.state.lastRunFailedAccountCount, 0)
    }

    // MARK: Cascade

    func testDeletingTheAccountRemovesItsCertificates() async throws {
        let other = AccountModel(id: "other", name: "Kept", providerType: .apple)
        try await storage.save(other, id: other.id)
        try await storage.save(snapshot([certificate("c1", expiresInDays: 9)], []), id: AppleSigningAssetsSnapshot.storageId(accountId: account.id))
        try await storage.save(snapshot([certificate("c2", expiresInDays: 9)], [], accountId: other.id),
                               id: AppleSigningAssetsSnapshot.storageId(accountId: other.id))

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: MockKeyStorable())

        let deleted = try await stored()
        XCTAssertNil(deleted)
        let kept = try await storage.fetch(AppleSigningAssetsSnapshot.self, id: AppleSigningAssetsSnapshot.storageId(accountId: other.id))
        XCTAssertEqual(kept?.certificates.map(\.id), ["c2"], "Another account's certificates stay")
    }

    // MARK: Dependency rule

    func testAProfileDependsOnTheCertificateOfACompatibleTypeExpiringTheSameDay() {
        let soon = certificate("soon", expiresInDays: 9)
        let later = certificate("later", expiresInDays: 214)
        let development = certificate("dev", type: "DEVELOPMENT", expiresInDays: 9)
        let profiles = [
            profile("Store CI", expiresInDays: 9.2),
            profile("Ad Hoc QA", type: "IOS_APP_ADHOC", expiresInDays: 8.9),
            profile("Store", expiresInDays: 215),
            profile("Team Development", type: "IOS_APP_DEVELOPMENT", expiresInDays: 9)
        ]
        let all = [soon, later, development]

        let soonNames = AppleSigningDependency.dependentProfiles(of: soon, in: all, profiles: profiles, now: now).map(\.name)
        let laterNames = AppleSigningDependency.dependentProfiles(of: later, in: all, profiles: profiles, now: now).map(\.name)
        let developmentNames = AppleSigningDependency.dependentProfiles(of: development, in: all, profiles: profiles, now: now).map(\.name)

        XCTAssertEqual(soonNames, ["Store CI", "Ad Hoc QA"])
        XCTAssertEqual(laterNames, ["Store"])
        XCTAssertEqual(developmentNames, ["Team Development"], "A development profile is signed by the development certificate")
    }

    func testTheOnlyCompatibleCertificateSignsEveryCompatibleProfile() {
        let only = certificate("only", expiresInDays: 9)
        let profiles = [profile("Store", expiresInDays: 300), profile("Dev", type: "IOS_APP_DEVELOPMENT", expiresInDays: 300)]

        let names = AppleSigningDependency.dependentProfiles(of: only, in: [only], profiles: profiles, now: now).map(\.name)

        XCTAssertEqual(names, ["Store"])
    }

    func testInvalidProfilesCountOnlyOnceTheCertificateExpired() {
        let expired = certificate("old", expiresInDays: -3)
        let valid = certificate("valid", expiresInDays: 9)
        let invalidOfExpired = profile("Broken", state: "INVALID", expiresInDays: -3)
        let invalidOfValid = profile("Revoked", state: "INVALID", expiresInDays: 9)

        XCTAssertEqual(AppleSigningDependency.dependentProfiles(of: expired, in: [expired, valid], profiles: [invalidOfExpired], now: now).map(\.name),
                       ["Broken"])
        XCTAssertTrue(AppleSigningDependency.dependentProfiles(of: valid, in: [expired, valid], profiles: [invalidOfValid], now: now).isEmpty)
    }

    // MARK: Card rules

    private func cards(_ snapshot: AppleSigningAssetsSnapshot) -> [TodayCard] {
        CertificatesTodayProvider.cards(snapshot: snapshot, now: now, calendar: calendar)
    }

    private func expiry(_ card: TodayCard?) -> TodayCertificateExpiry? {
        guard case .certificateExpiry(let item)? = card?.content else { return nil }
        return item
    }

    func testACertificateExpiringWithinThirtyDaysNeedsAttention() throws {
        let soon = certificate("soon", expiresInDays: 9)
        let card = try XCTUnwrap(cards(snapshot([soon], [profile("A", expiresInDays: 9), profile("B", expiresInDays: 9)])).first)

        XCTAssertEqual(card.section, .attention)
        XCTAssertEqual(card.id, "today.certificate.asc.soon.30d")
        XCTAssertEqual(card.dedupeKey, "certificate.soon")
        XCTAssertEqual(card.destination, .certificate(soon, accountId: "asc"))
        XCTAssertEqual(card.content.analyticsKind, "certificate_expiring")
        let item = try XCTUnwrap(expiry(card))
        XCTAssertEqual(item.daysLeft, 9)
        XCTAssertFalse(item.isExpired)
        XCTAssertEqual(item.dependentProfileNames, ["A", "B"])
    }

    func testACertificateGetsANewIdAtEachThresholdAndKeepsItWithin() throws {
        func id(expiresInDays days: Double) throws -> String {
            // An expired certificate shows while a (now invalid) profile
            // still references it.
            let dependent = days < 0 ? profile("Broken", state: "INVALID", expiresInDays: days) : profile("A", expiresInDays: days)
            let card = try XCTUnwrap(cards(snapshot([certificate("c", expiresInDays: days)], [dependent])).first)
            return card.id
        }
        XCTAssertEqual(try id(expiresInDays: 25), "today.certificate.asc.c.30d")
        XCTAssertEqual(try id(expiresInDays: 12), "today.certificate.asc.c.30d", "Same threshold: same id")
        XCTAssertEqual(try id(expiresInDays: 7), "today.certificate.asc.c.7d", "Urgent: a new occurrence")
        XCTAssertEqual(try id(expiresInDays: 2), "today.certificate.asc.c.7d")
        XCTAssertEqual(try id(expiresInDays: -1), "today.certificate.asc.c.expired", "Expired: a new occurrence")
    }

    func testTheWindowIsThirtyDays() {
        XCTAssertEqual(cards(snapshot([certificate("edge", expiresInDays: 30)], [])).count, 1)
        XCTAssertTrue(cards(snapshot([certificate("far", expiresInDays: 31)], [])).isEmpty, "Too far")
        XCTAssertTrue(cards(snapshot([certificate("none", expiresInDays: nil)], [])).isEmpty, "No date, no card")
    }

    func testTheSoonerTheHigher() throws {
        let urgent = try XCTUnwrap(cards(snapshot([certificate("a", expiresInDays: 5)], [])).first)
        let nine = try XCTUnwrap(cards(snapshot([certificate("b", expiresInDays: 9)], [])).first)
        let late = try XCTUnwrap(cards(snapshot([certificate("c", expiresInDays: 29)], [])).first)

        XCTAssertEqual(urgent.priority, CertificatesTodayProvider.Priority.urgent)
        XCTAssertGreaterThan(nine.priority, late.priority)
        XCTAssertGreaterThan(late.priority, StoreReviewsTodayProvider.Priority.lowRating, "Above a low rating")
    }

    func testAnExpiredCertificateNeedsAttentionOnlyWhileProfilesStillReferenceIt() throws {
        let expired = certificate("old", expiresInDays: -3)
        XCTAssertTrue(cards(snapshot([expired], [])).isEmpty, "Nothing depends on it: no card")

        let card = try XCTUnwrap(cards(snapshot([expired], [profile("Broken", state: "INVALID", expiresInDays: -3)])).first)
        XCTAssertEqual(card.section, .attention)
        XCTAssertEqual(card.priority, CertificatesTodayProvider.Priority.expired)
        XCTAssertEqual(card.content.analyticsKind, "certificate_expired")
        let item = try XCTUnwrap(expiry(card))
        XCTAssertTrue(item.isExpired)
        XCTAssertEqual(item.daysLeft, -3)
    }

    func testTheSameCertificateOfTwoAccountsShowsOnce() async throws {
        let shared = certificate("shared", expiresInDays: 9)
        let second = AccountModel(id: "asc2", name: "Northwind (second key)", providerType: .apple)
        try await storage.save(snapshot([shared], []), id: AppleSigningAssetsSnapshot.storageId(accountId: account.id))
        try await storage.save(snapshot([shared], [], accountId: second.id), id: AppleSigningAssetsSnapshot.storageId(accountId: second.id))
        let provider = CertificatesTodayProvider(storage: storage, calendar: calendar)

        let all = await provider.cards(context: TodayContext(now: now, accounts: [account.id: account, second.id: second]))
        let feed = TodayFeedBuilder.build(TodayFixtures.input(all))

        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(feed.section(.attention)?.cards.count, 1, "Deduped per certificate id")
    }

    func testTheProviderIgnoresAccountsThatAreGone() async throws {
        try await storage.save(snapshot([certificate("c1", expiresInDays: 9)], []), id: AppleSigningAssetsSnapshot.storageId(accountId: account.id))
        let provider = CertificatesTodayProvider(storage: storage, calendar: calendar)

        let cards = await provider.cards(context: TodayContext(now: now, accounts: [:]))

        XCTAssertTrue(cards.isEmpty)
    }

    func testTheCardReadsDaysAndDependents() throws {
        let card = try XCTUnwrap(cards(snapshot([certificate("soon", expiresInDays: 9)],
                                                [profile("A", expiresInDays: 9), profile("B", expiresInDays: 9)])).first)
        let presentation = TodayCardPresentation(card: card)

        XCTAssertEqual(presentation.subtitle, "Expires in 9 days · 2 profiles depend on it")
        XCTAssertEqual(presentation.detail, "A, B")
    }
}

// MARK: - Doubles

final class SpySigningFetcher: AppleSigningAssetsFetching, @unchecked Sendable {
    private let lock = NSLock()
    var certificates: [CertificateModel]
    var profiles: [ProvisioningProfileModel]
    var error: Error?
    private(set) var calls = 0

    init(certificates: [CertificateModel], profiles: [ProvisioningProfileModel]) {
        self.certificates = certificates
        self.profiles = profiles
    }

    func fetchCertificates() async throws -> [CertificateModel] {
        lock.lock(); defer { lock.unlock() }
        calls += 1
        if let error { throw error }
        return certificates
    }

    func fetchProfiles() async throws -> [ProvisioningProfileModel] {
        lock.lock(); defer { lock.unlock() }
        return profiles
    }
}

@MainActor
private final class NoDeliveryTargets: DeliveryTargetsSyncing {
    func run(failedAccountIds: Set<String>, notifies: Bool) async {}
}
