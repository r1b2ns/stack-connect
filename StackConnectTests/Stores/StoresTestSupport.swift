import Foundation
import StackProtocols
@testable import StackConnect

/// Builders and doubles shared by the Stores tests.
enum StoresFixtures {

    static let accountId = "6F1C2A4E-0000-4000-8000-000000000001"

    static func account(
        id: String = accountId,
        provider: ProviderType = .apple,
        bundles: [String]? = nil,
        developerId: String? = nil,
        rules: AccountRules = .allPermissions
    ) -> AccountModel {
        AccountModel(
            id: id,
            name: provider == .apple ? "ASC" : "Play",
            providerType: provider,
            rules: rules,
            appsBundles: bundles,
            googlePlayDeveloperId: developerId
        )
    }

    static func app(_ externalId: String, identifier: String? = nil, name: String? = nil, provider: ProviderType = .apple, accountId: String = accountId) -> StoreApp {
        StoreApp(
            id: "\(accountId).\(externalId)",
            origin: RecordOrigin(accountId: accountId, provider: provider, externalId: externalId),
            name: name ?? "App \(externalId)",
            identifier: identifier ?? "com.acme.\(externalId)",
            platforms: provider == .googlePlay ? [.android] : [],
            details: nil
        )
    }

    static func release(_ externalId: String, app: String, status: ReleaseStatus = .live, channel: ReleaseChannel = .production, provider: ProviderType = .apple, accountId: String = accountId) -> StoreRelease {
        StoreRelease(
            id: "\(accountId).\(externalId)",
            origin: RecordOrigin(accountId: accountId, provider: provider, externalId: externalId),
            appExternalId: app,
            versionName: "1.0",
            buildNumbers: [],
            channel: channel,
            status: status,
            rollout: nil,
            releaseNotes: [:],
            platform: .ios,
            createdAt: nil,
            details: nil
        )
    }

    static func member(_ externalId: String, access: AppAccess = .all, provider: ProviderType = .apple, accountId: String = accountId) -> TeamMember {
        TeamMember(
            id: "\(accountId).\(externalId)",
            origin: RecordOrigin(accountId: accountId, provider: provider, externalId: externalId),
            email: "\(externalId)@acme.com",
            name: externalId.capitalized,
            roles: [.developer],
            appAccess: access,
            state: .active,
            expiresAt: nil,
            details: nil
        )
    }

    static func json<T: Encodable>(_ value: T) -> String {
        String(data: try! JSONEncoder().encode(value), encoding: .utf8)!
    }
}

// MARK: - Golden blobs (stores-records-contract.md)

enum StoresGoldenBlobs {

    static let appleApp = """
    {
      "id": "6F1C2A4E-0000-4000-8000-000000000001.1234567890",
      "origin": {"accountId": "6F1C2A4E-0000-4000-8000-000000000001", "provider": "apple", "externalId": "1234567890"},
      "schemaVersion": 1,
      "name": "Acme",
      "identifier": "com.acme.app",
      "platforms": [],
      "details": {"appStore": {"rawPlatform": null}}
    }
    """

    static let playRelease = """
    {
      "id": "6F1C2A4E-0000-4000-8000-000000000001.com.acme.app/production/41,42",
      "origin": {"accountId": "6F1C2A4E-0000-4000-8000-000000000001", "provider": "googlePlay", "externalId": "com.acme.app/production/41,42"},
      "schemaVersion": 1,
      "appExternalId": "com.acme.app",
      "versionName": "2.6.0",
      "buildNumbers": ["41", "42"],
      "channel": {"kind": "production"},
      "status": "rollingOut",
      "rollout": {"fraction": 0.2, "isPaused": false, "phase": null},
      "releaseNotes": {"en-US": "Fixes", "pt-BR": "Correções"},
      "platform": "android",
      "createdAt": null,
      "details": {"googlePlay": {
        "track": "production",
        "rawStatus": "inProgress",
        "rawLifecycleState": "RELEASE_LIFECYCLE_STATE_PUBLISHED",
        "inAppUpdatePriority": 3,
        "countryTargeting": {"countries": ["BR"], "includeRestOfWorld": false}
      }}
    }
    """

    static let appleBuild = """
    {
      "id": "6F1C2A4E-0000-4000-8000-000000000001.b-1",
      "origin": {"accountId": "6F1C2A4E-0000-4000-8000-000000000001", "provider": "apple", "externalId": "b-1"},
      "schemaVersion": 1,
      "appExternalId": "1234567890",
      "buildNumber": "42",
      "versionName": "2.6.0",
      "platform": "ios",
      "uploadedAt": "2026-12-01T10:00:00Z",
      "expiresAt": "2027-03-01T10:00:00Z",
      "state": "valid",
      "iconUrl": "https://example.com/icon.png",
      "details": {"appStore": {
        "rawProcessingState": "VALID",
        "expired": false,
        "minOsVersion": "17.0",
        "externalBuildState": "READY_FOR_BETA_TESTING",
        "internalBuildState": "IN_BETA_TESTING",
        "betaReviewState": null,
        "buildAudienceType": "APP_STORE_ELIGIBLE",
        "usesNonExemptEncryption": false
      }}
    }
    """

    static let playMember = """
    {
      "id": "6F1C2A4E-0000-4000-8000-000000000001.dev@acme.com",
      "origin": {"accountId": "6F1C2A4E-0000-4000-8000-000000000001", "provider": "googlePlay", "externalId": "dev@acme.com"},
      "schemaVersion": 1,
      "email": "dev@acme.com",
      "name": null,
      "roles": ["developer", "support"],
      "appAccess": {"kind": "apps", "appExternalIds": ["com.acme.app"]},
      "state": "active",
      "expiresAt": null,
      "details": {"googlePlay": {
        "rawAccessState": "ACCESS_GRANTED",
        "developerAccountPermissions": [],
        "grants": [{"packageName": "com.acme.app", "appLevelPermissions": ["CAN_MANAGE_TRACK_APKS", "CAN_REPLY_TO_REVIEWS"]}],
        "partial": false
      }}
    }
    """

    static let appleTesterGroup = """
    {
      "id": "6F1C2A4E-0000-4000-8000-000000000001.g-1",
      "origin": {"accountId": "6F1C2A4E-0000-4000-8000-000000000001", "provider": "apple", "externalId": "g-1"},
      "schemaVersion": 1,
      "appExternalId": "1234567890",
      "name": "Public beta",
      "level": "open",
      "testerCount": null,
      "publicLink": "https://testflight.apple.com/join/abc",
      "createdAt": "2026-11-01T00:00:00Z",
      "details": {"appStore": {
        "isInternalGroup": false,
        "hasAccessToAllBuilds": null,
        "publicLinkEnabled": true,
        "feedbackEnabled": true
      }}
    }
    """

    static let appleListing = """
    {
      "id": "6F1C2A4E-0000-4000-8000-000000000001.1234567890/v-1/en-US",
      "origin": {"accountId": "6F1C2A4E-0000-4000-8000-000000000001", "provider": "apple", "externalId": "1234567890/v-1/en-US"},
      "schemaVersion": 1,
      "appExternalId": "1234567890",
      "releaseExternalId": "v-1",
      "locale": "en-US",
      "title": "Acme",
      "subtitle": "Ship faster",
      "description": "The app.",
      "keywords": "ship,store",
      "whatsNew": "Fixes",
      "promotionalText": "New!",
      "marketingUrl": "https://acme.com",
      "supportUrl": "https://acme.com/help",
      "details": {"appStore": {
        "versionLocalizationId": "vl-1",
        "appInfoLocalizationId": "ail-1",
        "privacyPolicyUrl": "https://acme.com/privacy"
      }}
    }
    """
}

// MARK: - Doubles

/// `StoresSyncing` that records its calls and runs an optional handler (e.g.
/// writes records into storage, like the core would).
final class MockStoresSync: StoresSyncing, @unchecked Sendable {

    private let lock = NSLock()
    private var _calls: [String] = []
    var error: Error?
    /// Runs on each call with its name, before `error` is thrown.
    var onCall: (@Sendable (String) async -> Void)?

    var calls: [String] { lock.withLock { _calls } }

    private func record(_ call: String) async throws {
        lock.withLock { _calls.append(call) }
        await onCall?(call)
        if let error { throw error }
    }

    func syncApps() async throws { try await record("apps") }
    func syncReleases(appExternalIds: [String]) async throws { try await record("releases:\(appExternalIds.joined(separator: ","))") }
    func syncBuilds(appExternalIds: [String]) async throws { try await record("builds:\(appExternalIds.joined(separator: ","))") }
    func syncTesterGroups(appExternalIds: [String]) async throws { try await record("testers:\(appExternalIds.joined(separator: ","))") }
    func syncReleasesAndTesterGroups(appExternalIds: [String]) async throws { try await record("releasesAndTesters:\(appExternalIds.joined(separator: ","))") }
    func syncListings(appExternalIds: [String]) async throws { try await record("listings:\(appExternalIds.joined(separator: ","))") }
    func syncTeam(developerId: String?) async throws { try await record("team:\(developerId ?? "nil")") }
}

/// `StoresSyncMaking` handing out one `MockStoresSync` (or none).
@MainActor
final class MockStoresSyncFactory: StoresSyncMaking {
    var sync: MockStoresSync?
    private(set) var askedAccountIds: [String] = []

    init(sync: MockStoresSync? = MockStoresSync()) {
        self.sync = sync
    }

    func makeSync(for account: AccountModel) -> (any StoresSyncing)? {
        askedAccountIds.append(account.id)
        return sync
    }
}
