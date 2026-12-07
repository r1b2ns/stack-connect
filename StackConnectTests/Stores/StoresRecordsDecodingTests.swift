import XCTest
@testable import StackConnect

/// The Stores records decode the core's blobs exactly as
/// `stores-records-contract.md` pins them (golden JSON), and land in
/// `NormalizedStore` through the blob bridge.
final class StoresRecordsDecodingTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: - Golden blobs

    func testAppleAppBlob() throws {
        let app = try decode(StoreApp.self, StoresGoldenBlobs.appleApp)

        XCTAssertEqual(app.id, "6F1C2A4E-0000-4000-8000-000000000001.1234567890")
        XCTAssertEqual(app.origin, RecordOrigin(accountId: StoresFixtures.accountId, provider: .apple, externalId: "1234567890"))
        XCTAssertEqual(app.name, "Acme")
        XCTAssertEqual(app.identifier, "com.acme.app")
        XCTAssertEqual(app.platforms, [])
        XCTAssertEqual(app.details, .appStore(StoreAppPlatformDetails(rawPlatform: nil)))
        XCTAssertEqual(app.id, app.origin.qualifiedId)
    }

    func testPlayReleaseBlob() throws {
        let release = try decode(StoreRelease.self, StoresGoldenBlobs.playRelease)

        XCTAssertEqual(release.origin.externalId, "com.acme.app/production/41,42")
        XCTAssertEqual(release.appExternalId, "com.acme.app")
        XCTAssertEqual(release.versionName, "2.6.0")
        XCTAssertEqual(release.buildNumbers, ["41", "42"])
        XCTAssertEqual(release.channel, .production)
        XCTAssertEqual(release.status, .rollingOut)
        XCTAssertEqual(release.rollout, Rollout(fraction: 0.2, isPaused: false, phase: nil))
        XCTAssertEqual(release.releaseNotes, ["en-US": "Fixes", "pt-BR": "Correções"])
        XCTAssertEqual(release.platform, .android)
        XCTAssertNil(release.createdAt)
        let details = try XCTUnwrap(release.details?.googlePlay)
        XCTAssertEqual(details.track, "production")
        XCTAssertEqual(details.rawStatus, "inProgress")
        XCTAssertEqual(details.rawLifecycleState, "RELEASE_LIFECYCLE_STATE_PUBLISHED")
        XCTAssertEqual(details.inAppUpdatePriority, 3)
        XCTAssertEqual(details.countryTargeting, CountryTargeting(countries: ["BR"], includeRestOfWorld: false))
    }

    func testTestingChannel() throws {
        let channel = try decode(ReleaseChannel.self, #"{"kind": "testing", "level": "internal", "name": "internal"}"#)
        XCTAssertEqual(channel, .testing(level: .internal, name: "internal"))
    }

    func testAppleBuildBlobWithDates() throws {
        let build = try decode(StoreBuild.self, StoresGoldenBlobs.appleBuild)

        XCTAssertEqual(build.appExternalId, "1234567890")
        XCTAssertEqual(build.buildNumber, "42")
        XCTAssertEqual(build.versionName, "2.6.0")
        XCTAssertEqual(build.platform, .ios)
        XCTAssertEqual(build.state, .valid)
        XCTAssertEqual(build.iconUrl, "https://example.com/icon.png")
        XCTAssertEqual(build.uploadedDate, Date(timeIntervalSince1970: 1_796_119_200))
        XCTAssertNotNil(build.expirationDate)
        let details = try XCTUnwrap(build.details?.appStore)
        XCTAssertEqual(details.rawProcessingState, "VALID")
        XCTAssertEqual(details.expired, false)
        XCTAssertNil(details.betaReviewState)
        XCTAssertEqual(details.usesNonExemptEncryption, false)
    }

    func testPlayTeamMemberBlob() throws {
        let member = try decode(TeamMember.self, StoresGoldenBlobs.playMember)

        XCTAssertEqual(member.email, "dev@acme.com")
        XCTAssertNil(member.name)
        XCTAssertEqual(member.displayName, "dev@acme.com")
        XCTAssertEqual(member.roles, [.developer, .support])
        XCTAssertEqual(member.appAccess, .apps(["com.acme.app"]))
        XCTAssertEqual(member.state, .active)
        let details = try XCTUnwrap(member.details?.googlePlay)
        XCTAssertEqual(details.grants, [PlayGrant(packageName: "com.acme.app", appLevelPermissions: ["CAN_MANAGE_TRACK_APKS", "CAN_REPLY_TO_REVIEWS"])])
        XCTAssertFalse(details.partial)
    }

    func testAppleTesterGroupBlob() throws {
        let group = try decode(TesterGroup.self, StoresGoldenBlobs.appleTesterGroup)

        XCTAssertEqual(group.name, "Public beta")
        XCTAssertEqual(group.level, .open)
        XCTAssertNil(group.testerCount)
        XCTAssertEqual(group.publicLink, "https://testflight.apple.com/join/abc")
        XCTAssertEqual(group.details?.appStore?.publicLinkEnabled, true)
        XCTAssertNil(group.details?.appStore?.hasAccessToAllBuilds)
        XCTAssertNotNil(group.createdDate)
    }

    func testAppleListingBlob() throws {
        let listing = try decode(StoreListing.self, StoresGoldenBlobs.appleListing)

        XCTAssertEqual(listing.releaseExternalId, "v-1")
        XCTAssertEqual(listing.locale, "en-US")
        XCTAssertEqual(listing.title, "Acme")
        XCTAssertEqual(listing.subtitle, "Ship faster")
        XCTAssertEqual(listing.description, "The app.")
        XCTAssertEqual(listing.keywords, "ship,store")
        XCTAssertEqual(listing.whatsNew, "Fixes")
        XCTAssertEqual(listing.details?.appStore?.privacyPolicyUrl, "https://acme.com/privacy")
    }

    // MARK: - Lenient decoding

    func testUnknownEnumValuesFallBackInsteadOfFailing() throws {
        let json = StoresGoldenBlobs.playRelease
            .replacingOccurrences(of: "\"rollingOut\"", with: "\"someNewStatus\"")
            .replacingOccurrences(of: "\"platform\": \"android\"", with: "\"platform\": \"carOS\"")
        let release = try decode(StoreRelease.self, json)
        XCTAssertEqual(release.status, .unknown)
        XCTAssertEqual(release.platform, .unknown)

        let member = try decode(TeamMember.self, StoresGoldenBlobs.playMember.replacingOccurrences(of: "\"support\"", with: "\"owner\""))
        XCTAssertEqual(member.roles, [.developer, .unknown])

        let build = try decode(StoreBuild.self, StoresGoldenBlobs.appleBuild.replacingOccurrences(of: "\"state\": \"valid\"", with: "\"state\": \"archived\""))
        XCTAssertEqual(build.state, .unknown)
    }

    func testMissingNullableKeysAndNullDetailsDecode() throws {
        let json = #"{"id":"a.1","origin":{"accountId":"a","provider":"apple","externalId":"1"},"name":"X","identifier":"com.x","platforms":["ios","visionOS"],"details":null}"#
        let app = try decode(StoreApp.self, json)
        XCTAssertNil(app.details)
        XCTAssertEqual(app.platforms, [.ios, .visionOS])
    }

    func testDatesAcceptFractionalSecondsAndOffsets() {
        XCTAssertEqual(StoreDate.parse("2026-12-01T10:00:00.000+00:00"), Date(timeIntervalSince1970: 1_796_119_200))
        XCTAssertEqual(StoreDate.parse("2026-12-01T10:00:00Z"), Date(timeIntervalSince1970: 1_796_119_200))
        XCTAssertNil(StoreDate.parse("not a date"))
        XCTAssertNil(StoreDate.parse(nil))
    }

    /// The stored payload keeps what the core's pruning reads back through
    /// `BlobStore.fetchAll`: `id`, `origin.accountId`, `appExternalId`.
    func testEncodedRecordKeepsTheCorePruningHead() throws {
        let release = try decode(StoreRelease.self, StoresGoldenBlobs.playRelease)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(release)) as? [String: Any])

        XCTAssertEqual(object["id"] as? String, release.id)
        XCTAssertEqual((object["origin"] as? [String: Any])?["accountId"] as? String, StoresFixtures.accountId)
        XCTAssertEqual(object["appExternalId"] as? String, "com.acme.app")
        XCTAssertEqual((object["channel"] as? [String: Any])?["kind"] as? String, "production")
        XCTAssertNotNil((object["details"] as? [String: Any])?["googlePlay"])
        XCTAssertEqual(try decode(StoreRelease.self, StoresFixtures.json(release)), release, "Round trip")
    }

    // MARK: - Registry and ingestion

    func testStoresTypesAreRegisteredUnderTheContractTypeNames() {
        XCTAssertEqual(
            NormalizedRecordTypes.stores.map { $0.storageKey },
            ["stores.app", "stores.release", "stores.build", "stores.team_member", "stores.tester_group", "stores.listing"]
        )
        for type in NormalizedRecordTypes.stores {
            XCTAssertEqual(type.schemaVersion, 1)
            XCTAssertNotNil(NormalizedRecordTypes.type(forStorageKey: type.storageKey))
        }
    }

    func testEveryGoldenBlobIsIngested() async throws {
        let storage = MockPersistentStorable()
        let store = NormalizedStore(storage: storage)
        let blobs: [(String, String)] = [
            ("stores.app", StoresGoldenBlobs.appleApp),
            ("stores.release", StoresGoldenBlobs.playRelease),
            ("stores.build", StoresGoldenBlobs.appleBuild),
            ("stores.team_member", StoresGoldenBlobs.playMember),
            ("stores.tester_group", StoresGoldenBlobs.appleTesterGroup),
            ("stores.listing", StoresGoldenBlobs.appleListing)
        ]
        for (type, json) in blobs {
            let ingested = try await store.ingestBlob(typeName: type, json: json)
            XCTAssertTrue(ingested, type)
        }

        let releases = try await store.fetchAll(StoreRelease.self, accountId: StoresFixtures.accountId)
        XCTAssertEqual(releases.map(\.status), [.rollingOut])
        let members = try await store.fetchAll(TeamMember.self, accountId: StoresFixtures.accountId)
        XCTAssertEqual(members.count, 1)
    }

    func testBlobOfAnotherSchemaVersionIsIgnored() async throws {
        let storage = MockPersistentStorable()
        let json = StoresGoldenBlobs.appleApp.replacingOccurrences(of: "\"schemaVersion\": 1", with: "\"schemaVersion\": 2")

        let ingested = try await NormalizedStore(storage: storage).ingestBlob(typeName: "stores.app", json: json)

        XCTAssertFalse(ingested)
    }
}
