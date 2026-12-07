import Foundation

// MARK: - Shared enums

/// A store platform (contract `StorePlatform`). Unknown raw values decode as
/// `.unknown`, so a newer core never drops a whole blob.
enum StorePlatform: String, Codable, Hashable, Sendable, CaseIterable {
    case ios
    case macOS
    case tvOS
    case visionOS
    case android
    case wearOS
    case androidTv
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = StorePlatform(rawValue: raw) ?? .unknown
    }
}

/// The normalized state of a release (contract `ReleaseStatus`, the plan's
/// status mapping). The store's raw value stays in the release `details`.
enum ReleaseStatus: String, Codable, Hashable, Sendable, CaseIterable {
    case draft
    case readyToSubmit
    case inReview
    case rejected
    case approvedNotLive
    case rollingOut
    case halted
    case live
    case replaced
    case removed
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ReleaseStatus(rawValue: raw) ?? .unknown
    }
}

/// How wide a testing channel or tester group reaches (contract `TestingLevel`).
enum TestingLevel: String, Codable, Hashable, Sendable, CaseIterable {
    case `internal`
    case closed
    case open
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TestingLevel(rawValue: raw) ?? .unknown
    }
}

/// The processing state of a build (contract `BuildState`).
enum BuildState: String, Codable, Hashable, Sendable, CaseIterable {
    case processing
    case valid
    case invalid
    case failed
    case expired
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = BuildState(rawValue: raw) ?? .unknown
    }
}

/// A normalized team role (contract `TeamRole`). The store's raw roles or
/// permissions stay in the member `details`.
enum TeamRole: String, Codable, Hashable, Sendable, CaseIterable {
    case accountHolder
    case admin
    case appManager
    case developer
    case marketing
    case finance
    case sales
    case support
    case reports
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TeamRole(rawValue: raw) ?? .unknown
    }
}

/// Where a team member stands (contract `MemberState`).
enum MemberState: String, Codable, Hashable, Sendable, CaseIterable {
    case active
    case invited
    case expired
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MemberState(rawValue: raw) ?? .unknown
    }
}

// MARK: - Tagged objects

/// Where a release goes: `{"kind": "production"}` or
/// `{"kind": "testing", "level": TestingLevel, "name": String}`.
enum ReleaseChannel: Codable, Hashable, Sendable {
    case production
    /// `name` is the store's own track name (e.g. `internal`, `wear:beta`).
    case testing(level: TestingLevel, name: String)

    private enum CodingKeys: String, CodingKey {
        case kind, level, name
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "production":
            self = .production
        default:
            // "testing", or a kind a newer core added: kept as a testing
            // channel so the release still shows.
            let level = try container.decodeIfPresent(TestingLevel.self, forKey: .level) ?? .unknown
            let name = try container.decodeIfPresent(String.self, forKey: .name) ?? kind
            self = .testing(level: level, name: name)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .production:
            try container.encode("production", forKey: .kind)
        case .testing(let level, let name):
            try container.encode("testing", forKey: .kind)
            try container.encode(level, forKey: .level)
            try container.encode(name, forKey: .name)
        }
    }

    var isProduction: Bool {
        if case .production = self { return true }
        return false
    }
}

/// Which apps a member reaches: `{"kind": "all"}` or
/// `{"kind": "apps", "appExternalIds": [String]}`.
enum AppAccess: Codable, Hashable, Sendable {
    case all
    case apps([String])

    private enum CodingKeys: String, CodingKey {
        case kind, appExternalIds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "all":
            self = .all
        default:
            self = .apps(try container.decodeIfPresent([String].self, forKey: .appExternalIds) ?? [])
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .all:
            try container.encode("all", forKey: .kind)
        case .apps(let ids):
            try container.encode("apps", forKey: .kind)
            try container.encode(ids, forKey: .appExternalIds)
        }
    }

    /// The member reaches the app `appExternalId`.
    func includes(appExternalId: String) -> Bool {
        switch self {
        case .all: return true
        case .apps(let ids): return ids.contains(appExternalId)
        }
    }
}

// MARK: - Shared nested objects

/// A staged rollout: ASC phased release or Play `userFraction`.
struct Rollout: Codable, Hashable, Sendable {
    /// `0...1`.
    var fraction: Double?
    var isPaused: Bool
    /// ASC phased release day (`currentDayNumber`); `nil` for Google Play.
    var phase: Int?
}

/// Google Play country targeting of a release.
struct CountryTargeting: Codable, Hashable, Sendable {
    /// CLDR region codes, e.g. `BR`.
    var countries: [String]
    var includeRestOfWorld: Bool
}

/// One Google Play user's access to one app.
struct PlayGrant: Codable, Hashable, Sendable {
    var packageName: String
    var appLevelPermissions: [String]
}

// MARK: - Details

/// The store-only part of a record: `{"appStore": {...}}` or
/// `{"googlePlay": {...}}`. Shown only in that store's own section.
enum StoreDetails<AppStore: Codable & Hashable & Sendable, GooglePlay: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    case appStore(AppStore)
    case googlePlay(GooglePlay)

    private enum CodingKeys: String, CodingKey {
        case appStore, googlePlay
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let appStore = try container.decodeIfPresent(AppStore.self, forKey: .appStore) {
            self = .appStore(appStore)
        } else if let googlePlay = try container.decodeIfPresent(GooglePlay.self, forKey: .googlePlay) {
            self = .googlePlay(googlePlay)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown store details"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .appStore(let value): try container.encode(value, forKey: .appStore)
        case .googlePlay(let value): try container.encode(value, forKey: .googlePlay)
        }
    }

    var appStore: AppStore? {
        if case .appStore(let value) = self { return value }
        return nil
    }

    var googlePlay: GooglePlay? {
        if case .googlePlay(let value) = self { return value }
        return nil
    }
}

// MARK: - Per-app records

/// A Stores record that belongs to one app (`StoreApp.origin.externalId`).
protocol StoresPerAppRecord: NormalizedRecord {
    var appExternalId: String { get }
}

extension NormalizedRecord {
    /// The account-qualified id of an app: `StoreApp.id` of `appExternalId`.
    static func storeAppId(accountId: String, appExternalId: String) -> String {
        "\(accountId).\(appExternalId)"
    }
}

// MARK: - Dates

/// The core hands dates over as the store's raw ISO 8601 / RFC 3339 strings
/// (`2026-12-01T10:00:00Z`, `2026-12-01T10:00:00.000+00:00`). Records keep
/// the string; screens read it through this parser.
enum StoreDate {

    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let date = try? Date(raw, strategy: .iso8601) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

// MARK: - StoreApp

struct StoreAppPlatformDetails: Codable, Hashable, Sendable {
    var rawPlatform: String?
}

typealias StoreAppDetails = StoreDetails<StoreAppPlatformDetails, StoreAppPlatformDetails>

/// An app of a store account (`stores.app`). `externalId`: the App Store
/// Connect app id or the Google Play package name.
struct StoreApp: NormalizedRecord {
    static let storageKey = "stores.app"
    static let schemaVersion = 1

    /// `"{accountId}.{externalId}"`, as the core writes it.
    let id: String
    let origin: RecordOrigin
    var name: String
    /// Bundle ID or package name.
    var identifier: String
    /// ASC: always `[]` (read the releases). Play: `["android"]`.
    var platforms: [StorePlatform]
    var details: StoreAppDetails?
}

// MARK: - StoreRelease

struct StoreReleaseAppStoreDetails: Codable, Hashable, Sendable {
    var rawState: String?
    var appVersionState: String?
    var copyright: String?
    var releaseType: String?
    var rawPlatform: String?
    var phasedReleaseId: String?
    var phasedReleaseState: String?
    var phasedReleaseStartDate: String?
    var phasedReleaseTotalPauseDuration: Int?
}

struct StoreReleaseGooglePlayDetails: Codable, Hashable, Sendable {
    var track: String
    var rawStatus: String?
    var rawLifecycleState: String?
    var inAppUpdatePriority: Int?
    var countryTargeting: CountryTargeting?
}

typealias StoreReleaseDetails = StoreDetails<StoreReleaseAppStoreDetails, StoreReleaseGooglePlayDetails>

/// A release (`stores.release`): an App Store version or a Google Play track
/// release.
struct StoreRelease: StoresPerAppRecord {
    static let storageKey = "stores.release"
    static let schemaVersion = 1

    let id: String
    let origin: RecordOrigin
    let appExternalId: String
    var versionName: String?
    /// Play: version codes, sorted numerically. ASC: `[]`.
    var buildNumbers: [String]
    var channel: ReleaseChannel
    var status: ReleaseStatus
    var rollout: Rollout?
    /// Locale → text. Play only (ASC notes are `StoreListing.whatsNew`).
    var releaseNotes: [String: String]
    var platform: StorePlatform?
    /// Raw ISO 8601 string (ASC `createdDate`); read `createdDate`.
    var createdAt: String?
    var details: StoreReleaseDetails?

    var createdDate: Date? { StoreDate.parse(createdAt) }
}

// MARK: - StoreBuild

struct StoreBuildAppStoreDetails: Codable, Hashable, Sendable {
    var rawProcessingState: String?
    var expired: Bool?
    var minOsVersion: String?
    var externalBuildState: String?
    var internalBuildState: String?
    var betaReviewState: String?
    var buildAudienceType: String?
    var usesNonExemptEncryption: Bool?
}

struct StoreBuildGooglePlayDetails: Codable, Hashable, Sendable {
    var sha256: String?
}

typealias StoreBuildDetails = StoreDetails<StoreBuildAppStoreDetails, StoreBuildGooglePlayDetails>

/// A build (`stores.build`): an ASC build or a Play app bundle.
struct StoreBuild: StoresPerAppRecord {
    static let storageKey = "stores.build"
    static let schemaVersion = 1

    let id: String
    let origin: RecordOrigin
    let appExternalId: String
    /// ASC build `version`, Play version code.
    var buildNumber: String
    /// ASC marketing version; `nil` for Play.
    var versionName: String?
    var platform: StorePlatform?
    var uploadedAt: String?
    var expiresAt: String?
    var state: BuildState
    var iconUrl: String?
    var details: StoreBuildDetails?

    var uploadedDate: Date? { StoreDate.parse(uploadedAt) }
    var expirationDate: Date? { StoreDate.parse(expiresAt) }
}

// MARK: - TeamMember

struct TeamMemberAppStoreDetails: Codable, Hashable, Sendable {
    var rawRoles: [String]
    var provisioningAllowed: Bool
    var isPending: Bool
}

struct TeamMemberGooglePlayDetails: Codable, Hashable, Sendable {
    var rawAccessState: String?
    var developerAccountPermissions: [String]
    var grants: [PlayGrant]
    var partial: Bool
}

typealias TeamMemberDetails = StoreDetails<TeamMemberAppStoreDetails, TeamMemberGooglePlayDetails>

/// A user of a store account (`stores.team_member`).
struct TeamMember: NormalizedRecord {
    static let storageKey = "stores.team_member"
    static let schemaVersion = 1

    let id: String
    let origin: RecordOrigin
    var email: String?
    var name: String?
    /// In enum order, no duplicates.
    var roles: [TeamRole]
    var appAccess: AppAccess
    var state: MemberState
    var expiresAt: String?
    var details: TeamMemberDetails?

    var expirationDate: Date? { StoreDate.parse(expiresAt) }

    /// The name, else the e-mail, else the store's id.
    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return email ?? origin.externalId
    }
}

// MARK: - TesterGroup

struct TesterGroupAppStoreDetails: Codable, Hashable, Sendable {
    var isInternalGroup: Bool?
    var hasAccessToAllBuilds: Bool?
    var publicLinkEnabled: Bool?
    var feedbackEnabled: Bool?
}

struct TesterGroupGooglePlayDetails: Codable, Hashable, Sendable {
    var track: String
    var releaseCount: Int
}

typealias TesterGroupDetails = StoreDetails<TesterGroupAppStoreDetails, TesterGroupGooglePlayDetails>

/// A tester group (`stores.tester_group`): a TestFlight beta group or a Play
/// testing track.
struct TesterGroup: StoresPerAppRecord {
    static let storageKey = "stores.tester_group"
    static let schemaVersion = 1

    let id: String
    let origin: RecordOrigin
    let appExternalId: String
    var name: String
    var level: TestingLevel
    var testerCount: Int?
    var publicLink: String?
    var createdAt: String?
    var details: TesterGroupDetails?

    var createdDate: Date? { StoreDate.parse(createdAt) }
}

// MARK: - StoreListing

struct StoreListingAppStoreDetails: Codable, Hashable, Sendable {
    var versionLocalizationId: String?
    var appInfoLocalizationId: String?
    var privacyPolicyUrl: String?
}

struct StoreListingGooglePlayDetails: Codable, Hashable, Sendable {
    var videoUrl: String?
}

typealias StoreListingDetails = StoreDetails<StoreListingAppStoreDetails, StoreListingGooglePlayDetails>

/// The store text of one locale (`stores.listing`).
struct StoreListing: StoresPerAppRecord {
    static let storageKey = "stores.listing"
    static let schemaVersion = 1

    let id: String
    let origin: RecordOrigin
    let appExternalId: String
    /// ASC: the version (`StoreRelease.origin.externalId`) the text belongs to.
    var releaseExternalId: String?
    /// BCP-47.
    var locale: String
    var title: String?
    var subtitle: String?
    var description: String?
    var keywords: String?
    var whatsNew: String?
    var promotionalText: String?
    var marketingUrl: String?
    var supportUrl: String?
    var details: StoreListingDetails?
}

// MARK: - Registry

extension NormalizedRecordTypes {
    /// The Stores records the core writes through the `BlobStore` port.
    static let stores: [any NormalizedRecord.Type] = [
        StoreApp.self,
        StoreRelease.self,
        StoreBuild.self,
        TeamMember.self,
        TesterGroup.self,
        StoreListing.self
    ]

    /// The per-app Stores records (pruned when their app leaves).
    static let storesPerApp: [any StoresPerAppRecord.Type] = [
        StoreRelease.self,
        StoreBuild.self,
        TesterGroup.self,
        StoreListing.self
    ]
}
