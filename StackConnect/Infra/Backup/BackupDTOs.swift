import Foundation

// The DTOs of each backup section (plan `full-backup.md` §3.1, §4.2). They
// are the file format: a field may be added (decoded as optional), never
// renamed or removed within a `schemaVersion`.
//
// A few nested values reuse a stored model's own Codable shape where that
// shape is already a persisted, versioned format with tolerant decoding:
// `StackProjectItem` (stable `type` discriminator, unknown kinds kept raw),
// `AccountRules` (missing resources decode empty), `NowWidgetLayout`
// (versioned, unknown widget kinds dropped) and `HomeWidgetConfiguration`
// (decoded entry by entry, an unreadable one is dropped).

// MARK: - Accounts

/// One account of the `accounts` section.
struct BackupAccountDTO: Codable, Equatable, Sendable {
    var account: BackupAccountModelDTO
    /// Provider credentials, keyed by `AccountTransferCredentials.Key`. `nil`
    /// for a personal login (`needsSignIn`). Secret: never logged.
    var credentials: [String: String]?
    /// The account was a personal login (Apple ID session, Google sign-in):
    /// it comes without credentials and asks for a sign-in on first use
    /// (plan D3).
    var needsSignIn: Bool
}

/// The fields of `AccountModel` a backup carries. Derived fields
/// (`hasPendingAgreements`, `pendingAgreementsDetectedAt`) are left out.
struct BackupAccountModelDTO: Codable, Equatable, Sendable {
    var id: String
    var name: String
    /// An account of a provider this version doesn't know fails to decode and
    /// is dropped from the list (`BackupLossyList`).
    var providerType: ProviderType
    var createdAt: Date
    var rules: AccountRules
    var origin: AccountOrigin
    var role: AccountRole
    var expirationDate: Date?
    var appsBundles: [String]?
    var googlePlayDeveloperId: String?
    var authMethod: AccountAuthMethod

    init(_ account: AccountModel) {
        id = account.id
        name = account.name
        providerType = account.providerType
        createdAt = account.createdAt
        rules = account.rules
        origin = account.origin
        role = account.role
        expirationDate = account.expirationDate
        appsBundles = account.appsBundles
        googlePlayDeveloperId = account.googlePlayDeveloperId
        authMethod = account.authMethod
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, providerType, createdAt, rules, origin, role, expirationDate, appsBundles
        case googlePlayDeveloperId, authMethod
    }

    /// Unknown `origin` / `role` / `authMethod` values (written by a newer
    /// app) fall back to the defaults `AccountModel` uses for stored rows.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        providerType = try container.decode(ProviderType.self, forKey: .providerType)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        rules = try container.decodeIfPresent(AccountRules.self, forKey: .rules) ?? AccountRules()
        origin = (try? container.decodeIfPresent(AccountOrigin.self, forKey: .origin)).flatMap { $0 } ?? .created
        role = (try? container.decodeIfPresent(AccountRole.self, forKey: .role)).flatMap { $0 } ?? .unspecified
        expirationDate = try container.decodeIfPresent(Date.self, forKey: .expirationDate)
        appsBundles = try container.decodeIfPresent([String].self, forKey: .appsBundles)
        googlePlayDeveloperId = try container.decodeIfPresent(String.self, forKey: .googlePlayDeveloperId)
        authMethod = (try? container.decodeIfPresent(AccountAuthMethod.self, forKey: .authMethod)).flatMap { $0 } ?? .keyFile
    }
}

// MARK: - Projects

/// The `projects` section: groups, projects and the photos of photo icons.
struct BackupProjectsDTO: Codable, Equatable, Sendable {
    var groups: [BackupProjectGroupDTO]
    var projects: [BackupProjectDTO]
    /// The photo of each project whose icon is a photo, keyed by the
    /// project id (`UUID.uuidString`). The file name on the old device is
    /// never written: the importer stores the bytes under a new name.
    var icons: [String: BackupProjectPhotoDTO]
}

struct BackupProjectGroupDTO: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    var sortIndex: Int

    init(_ group: StackProjectGroup) {
        id = group.id
        name = group.name
        createdAt = group.createdAt
        sortIndex = group.sortIndex
    }
}

struct BackupProjectDTO: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var items: [StackProjectItem]
    var createdAt: Date
    var sortIndex: Int
    var favoriteItems: [StackProjectItem]
    /// `StackProjectColor` raw value; unknown values read as no color.
    var color: String?
    var description: String?
    var groupId: UUID?
    var icon: BackupProjectIconDTO?

    /// `icon` is passed in: the builder decides it (a missing photo becomes
    /// `.initials`).
    init(_ project: StackProject, icon: BackupProjectIconDTO?) {
        id = project.id
        name = project.name
        items = project.items
        createdAt = project.createdAt
        sortIndex = project.sortIndex
        favoriteItems = project.favoriteItems
        color = project.color?.rawValue
        description = project.description
        groupId = project.groupId
        self.icon = icon
    }
}

/// A project's icon (plan §3.2). A photo carries no file name: its bytes are
/// in `BackupProjectsDTO.icons`.
struct BackupProjectIconDTO: Codable, Equatable, Sendable {

    enum Kind: String, Codable, Sendable {
        case initials, symbol, photo, app
    }

    var type: Kind
    /// SF Symbol name, for `.symbol`.
    var symbol: String?
    /// The app lending its store icon, for `.app`.
    var item: StackProjectItem?

    static let initials = BackupProjectIconDTO(type: .initials, symbol: nil, item: nil)
    static let photo = BackupProjectIconDTO(type: .photo, symbol: nil, item: nil)

    static func symbol(_ name: String) -> BackupProjectIconDTO {
        BackupProjectIconDTO(type: .symbol, symbol: name, item: nil)
    }

    static func app(_ item: StackProjectItem) -> BackupProjectIconDTO {
        BackupProjectIconDTO(type: .app, symbol: nil, item: item)
    }

    /// The icon to store, for every kind but `.photo` (whose file name only
    /// exists once the importer wrote the bytes). `nil` when malformed.
    var nonPhotoIcon: StackProjectIcon? {
        switch type {
        case .initials: return .initials
        case .symbol:   return symbol.map(StackProjectIcon.symbol)
        case .app:      return item.flatMap { StackProjectIcon.canLendIcon($0) ? .app($0) : nil }
        case .photo:    return nil
        }
    }
}

/// The bytes of a project photo, as stored on the old device.
struct BackupProjectPhotoDTO: Codable, Equatable, Sendable {

    enum ImageType: String, Codable, Sendable {
        case png, jpeg

        /// The type of `data`, from its signature; JPEG when unknown (the
        /// editor writes JPEG).
        static func detect(_ data: Data) -> ImageType {
            data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? .png : .jpeg
        }
    }

    var type: ImageType
    /// Base64 in the JSON.
    var data: Data
}

// MARK: - Home

/// The `home` section: replaces the current layout on import (plan D5).
struct BackupHomeDTO: Codable, Equatable, Sendable {
    /// The Now board (`now.widgetLayout`); `nil` when none was saved.
    var nowLayout: NowWidgetLayout?
    /// The Home widgets (`home.widget.configurations`); `nil` when none were
    /// saved (the defaults apply).
    var widgetConfigurations: [HomeWidgetConfiguration]?
    /// The account list sections the user collapsed.
    var collapsedAccountGroupIds: [String]

    init(nowLayout: NowWidgetLayout?, widgetConfigurations: [HomeWidgetConfiguration]?, collapsedAccountGroupIds: [String]) {
        self.nowLayout = nowLayout
        self.widgetConfigurations = widgetConfigurations
        self.collapsedAccountGroupIds = collapsedAccountGroupIds
    }

    private enum CodingKeys: String, CodingKey {
        case nowLayout, widgetConfigurations, collapsedAccountGroupIds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nowLayout = try? container.decodeIfPresent(NowWidgetLayout.self, forKey: .nowLayout)
        widgetConfigurations = try container
            .decodeIfPresent(BackupLossyList<HomeWidgetConfiguration>.self, forKey: .widgetConfigurations)?.elements
        collapsedAccountGroupIds = try container.decodeIfPresent([String].self, forKey: .collapsedAccountGroupIds) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(nowLayout, forKey: .nowLayout)
        try container.encodeIfPresent(widgetConfigurations, forKey: .widgetConfigurations)
        try container.encode(collapsedAccountGroupIds, forKey: .collapsedAccountGroupIds)
    }
}

// MARK: - Annotations

/// The `annotations` section: the user's own flags and orders.
struct BackupAnnotationsDTO: Codable, Equatable, Sendable {
    /// `RecordAnnotation` rows (`annotation.record`), except the code
    /// repositories' (`code.repository`, in `codeRepositories`).
    var records: [BackupRecordAnnotationDTO]
    /// `isFavorite` / `isArchived` read from the cache rows `AppModel` and
    /// `GooglePlayAppItem` (caches are not backed up): re-applied after the
    /// account's first sync on the new device (plan §6.5).
    var appFlags: [BackupAppFlagsDTO]
    /// `FirebaseProjectMenuOrder` (`firebase-menu-order.<projectId>`).
    var firebaseMenuOrders: [BackupFirebaseMenuOrderDTO]
    /// `analytics.favorites.<appId>` / `analytics.hidden.<appId>`.
    var analyticsReports: [BackupAnalyticsReportsDTO]

    init(
        records: [BackupRecordAnnotationDTO] = [],
        appFlags: [BackupAppFlagsDTO] = [],
        firebaseMenuOrders: [BackupFirebaseMenuOrderDTO] = [],
        analyticsReports: [BackupAnalyticsReportsDTO] = []
    ) {
        self.records = records
        self.appFlags = appFlags
        self.firebaseMenuOrders = firebaseMenuOrders
        self.analyticsReports = analyticsReports
    }

    private enum CodingKeys: String, CodingKey {
        case records, appFlags, firebaseMenuOrders, analyticsReports
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        records = try container.decodeIfPresent(BackupLossyList<BackupRecordAnnotationDTO>.self, forKey: .records)?.elements ?? []
        appFlags = try container.decodeIfPresent(BackupLossyList<BackupAppFlagsDTO>.self, forKey: .appFlags)?.elements ?? []
        firebaseMenuOrders = try container.decodeIfPresent(BackupLossyList<BackupFirebaseMenuOrderDTO>.self, forKey: .firebaseMenuOrders)?.elements ?? []
        analyticsReports = try container.decodeIfPresent(BackupLossyList<BackupAnalyticsReportsDTO>.self, forKey: .analyticsReports)?.elements ?? []
    }
}

struct BackupRecordAnnotationDTO: Codable, Equatable, Sendable {
    var storageKey: String
    var recordId: String
    var accountId: String
    var isFavorite: Bool
    var isArchived: Bool
    var sortIndex: Int?
    var menuOrder: [String]?
    var updatedAt: Date

    init(_ annotation: RecordAnnotation) {
        storageKey = annotation.storageKey
        recordId = annotation.recordId
        accountId = annotation.accountId
        isFavorite = annotation.isFavorite
        isArchived = annotation.isArchived
        sortIndex = annotation.sortIndex
        menuOrder = annotation.menuOrder
        updatedAt = annotation.updatedAt
    }
}

/// An app's favorite / archived flags taken out of a cache row.
struct BackupAppFlagsDTO: Codable, Equatable, Sendable {

    enum Store: String, Codable, Sendable {
        /// `AppModel` (App Store Connect); `appId` is `AppModel.id`.
        case appStore
        /// `GooglePlayAppItem`; `appId` is the package name.
        case googlePlay
    }

    var store: Store
    var accountId: String
    var appId: String
    var isFavorite: Bool
    var isArchived: Bool
}

struct BackupFirebaseMenuOrderDTO: Codable, Equatable, Sendable {
    var projectId: String
    var orderedItems: [String]
}

struct BackupAnalyticsReportsDTO: Codable, Equatable, Sendable {
    var appId: String
    var favorites: [String]
    var hidden: [String]
}

// MARK: - Push

/// The `push` section. Never anything about the relay: no hook ids, no hook
/// URLs, no device tokens, no relay host (plan §3.1, §3.3). The importer
/// re-registers the hooks once this device has a push identity.
struct BackupPushDTO: Codable, Equatable, Sendable {
    /// `PushAlertPreferencesRecord.categories`; `nil` when never saved.
    var alertCategories: [String: Bool]?
    var googlePlayReleaseAlerts: [BackupGooglePlayReleaseAlertsDTO]
    /// The repositories whose CI runs were followed (repository + scope).
    /// An Azure DevOps repository brings its project hook back with it
    /// (`CIWebhookRegistrar.ensureAzureProjectSet`), so the project ids an
    /// earlier file carried (`azureProjectIds`) are no longer written nor
    /// read.
    var watchedRepositories: [BackupWatchedRepositoryDTO]
    /// App Store Connect apps with alerts on (Settings › Push › App Store
    /// Connect): account + app only, never the webhook id, URL or secret.
    var appStoreApps: [BackupPushAppDTO]
    /// App Store Connect apps with revenue alerts on (App Store Server
    /// Notifications): account + app only, never the hook URL.
    var appStoreRevenueApps: [BackupPushAppDTO]
    /// Google Play accounts with revenue alerts on: the apps and categories,
    /// never the Pub/Sub subscription nor the hook.
    var googlePlayRevenue: [BackupGooglePlayRevenueDTO]

    private enum CodingKeys: String, CodingKey {
        case alertCategories, googlePlayReleaseAlerts, watchedRepositories
        case appStoreApps, appStoreRevenueApps, googlePlayRevenue
    }

    init(
        alertCategories: [String: Bool]? = nil,
        googlePlayReleaseAlerts: [BackupGooglePlayReleaseAlertsDTO] = [],
        watchedRepositories: [BackupWatchedRepositoryDTO] = [],
        appStoreApps: [BackupPushAppDTO] = [],
        appStoreRevenueApps: [BackupPushAppDTO] = [],
        googlePlayRevenue: [BackupGooglePlayRevenueDTO] = []
    ) {
        self.alertCategories = alertCategories
        self.googlePlayReleaseAlerts = googlePlayReleaseAlerts
        self.watchedRepositories = watchedRepositories
        self.appStoreApps = appStoreApps
        self.appStoreRevenueApps = appStoreRevenueApps
        self.googlePlayRevenue = googlePlayRevenue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        alertCategories = try container.decodeIfPresent([String: Bool].self, forKey: .alertCategories)
        googlePlayReleaseAlerts = try container
            .decodeIfPresent(BackupLossyList<BackupGooglePlayReleaseAlertsDTO>.self, forKey: .googlePlayReleaseAlerts)?.elements ?? []
        watchedRepositories = try container
            .decodeIfPresent(BackupLossyList<BackupWatchedRepositoryDTO>.self, forKey: .watchedRepositories)?.elements ?? []
        appStoreApps = try container.decodeIfPresent(BackupLossyList<BackupPushAppDTO>.self, forKey: .appStoreApps)?.elements ?? []
        appStoreRevenueApps = try container
            .decodeIfPresent(BackupLossyList<BackupPushAppDTO>.self, forKey: .appStoreRevenueApps)?.elements ?? []
        googlePlayRevenue = try container
            .decodeIfPresent(BackupLossyList<BackupGooglePlayRevenueDTO>.self, forKey: .googlePlayRevenue)?.elements ?? []
    }
}

/// An App Store Connect app with an alert or revenue hook on: which account,
/// which app. The hook itself is device-bound and made again on import.
struct BackupPushAppDTO: Codable, Equatable, Hashable, Sendable {
    var accountId: String
    /// The App Store Connect app id (`AppModel.id`).
    var appId: String
}

/// A Google Play account with revenue alerts on.
struct BackupGooglePlayRevenueDTO: Codable, Equatable, Sendable {
    var accountId: String
    var apps: [App]
    /// Raw `GooglePlayRevenueCategory` values; a missing one takes its
    /// default, an unknown one is ignored on import.
    var categories: [String: Bool]

    struct App: Codable, Equatable, Hashable, Sendable {
        var packageName: String
        /// The app's title when known, else empty.
        var name: String
    }
}

struct BackupGooglePlayReleaseAlertsDTO: Codable, Equatable, Sendable {
    var accountId: String
    var isOn: Bool
}

struct BackupWatchedRepositoryDTO: Codable, Equatable, Sendable {
    var accountId: String
    var host: CodeHostKind
    /// `CodeRepository.id` ("github:owner/name").
    var repositoryId: String
    /// `CodeRepository.fullPath`.
    var repositoryName: String
    var scope: CIPushScope

    init(_ subscription: CIPushSubscription) {
        accountId = subscription.accountId
        host = subscription.host
        repositoryId = subscription.repositoryId
        repositoryName = subscription.repositoryName
        scope = subscription.scope
    }
}

// MARK: - Code repositories

/// A repository's favorite / archived flags (`RecordAnnotation` under
/// `CodeRepository.storageKey`). Which repositories an account imports is its
/// scope, carried by the account (`BackupAccountModelDTO.appsBundles`).
struct BackupCodeRepositoryDTO: Codable, Equatable, Sendable {
    var accountId: String
    /// `CodeRepository.id` ("github:owner/name").
    var repositoryId: String
    var isFavorite: Bool
    var isArchived: Bool
    var sortIndex: Int?
}

// MARK: - Authenticator

/// An Authenticator account, secret included (selected by default, plan D2).
struct BackupAuthenticatorAccountDTO: Codable, Equatable, Sendable {
    var id: UUID
    var issuer: String
    var accountName: String
    /// The raw secret, base64 in the JSON. Never logged.
    var secret: Data
    var algorithm: OTPAlgorithm
    var digits: Int
    var period: TimeInterval
    var sortOrder: Int
    var linkedAccountId: String?
    var createdAt: Date

    init(_ account: AuthenticatorAccount) {
        id = account.id
        issuer = account.issuer
        accountName = account.accountName
        secret = account.secret
        algorithm = account.algorithm
        digits = account.digits
        period = account.period
        sortOrder = account.sortOrder
        linkedAccountId = account.linkedAccountId
        createdAt = account.createdAt
    }
}

// MARK: - Preferences

/// The `preferences` section. Every value is optional: `nil` means the
/// setting was never changed on the old device, so the new one keeps its
/// own default.
struct BackupPreferencesDTO: Codable, Equatable, Sendable {
    var preReviewChecklistEnabled: Bool?
    var analyticsEnabled: Bool?
    /// Applied only if the new device can evaluate the lock policy.
    var appLockEnabled: Bool?
    /// `AppLockInterval` seconds.
    var appLockInterval: Int?
    var authenticatorHideCodes: Bool?
    var authenticatorGroupByLinkedAccount: Bool?
    var networkAuditRetentionDays: Int?
    var networkAuditFullBodies: Bool?
    /// `OnboardingProfile` raw value. Read only (files made before the
    /// profile moved to `BackupPayload.profile`); never written again.
    var onboardingProfile: String?
    var replyTemplates: [BackupReplyTemplateDTO]

    init(
        preReviewChecklistEnabled: Bool? = nil,
        analyticsEnabled: Bool? = nil,
        appLockEnabled: Bool? = nil,
        appLockInterval: Int? = nil,
        authenticatorHideCodes: Bool? = nil,
        authenticatorGroupByLinkedAccount: Bool? = nil,
        networkAuditRetentionDays: Int? = nil,
        networkAuditFullBodies: Bool? = nil,
        onboardingProfile: String? = nil,
        replyTemplates: [BackupReplyTemplateDTO] = []
    ) {
        self.preReviewChecklistEnabled = preReviewChecklistEnabled
        self.analyticsEnabled = analyticsEnabled
        self.appLockEnabled = appLockEnabled
        self.appLockInterval = appLockInterval
        self.authenticatorHideCodes = authenticatorHideCodes
        self.authenticatorGroupByLinkedAccount = authenticatorGroupByLinkedAccount
        self.networkAuditRetentionDays = networkAuditRetentionDays
        self.networkAuditFullBodies = networkAuditFullBodies
        self.onboardingProfile = onboardingProfile
        self.replyTemplates = replyTemplates
    }

    private enum CodingKeys: String, CodingKey {
        case preReviewChecklistEnabled, analyticsEnabled, appLockEnabled, appLockInterval
        case authenticatorHideCodes, authenticatorGroupByLinkedAccount
        case networkAuditRetentionDays, networkAuditFullBodies, onboardingProfile, replyTemplates
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preReviewChecklistEnabled = try container.decodeIfPresent(Bool.self, forKey: .preReviewChecklistEnabled)
        analyticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .analyticsEnabled)
        appLockEnabled = try container.decodeIfPresent(Bool.self, forKey: .appLockEnabled)
        appLockInterval = try container.decodeIfPresent(Int.self, forKey: .appLockInterval)
        authenticatorHideCodes = try container.decodeIfPresent(Bool.self, forKey: .authenticatorHideCodes)
        authenticatorGroupByLinkedAccount = try container.decodeIfPresent(Bool.self, forKey: .authenticatorGroupByLinkedAccount)
        networkAuditRetentionDays = try container.decodeIfPresent(Int.self, forKey: .networkAuditRetentionDays)
        networkAuditFullBodies = try container.decodeIfPresent(Bool.self, forKey: .networkAuditFullBodies)
        onboardingProfile = try container.decodeIfPresent(String.self, forKey: .onboardingProfile)
        replyTemplates = try container.decodeIfPresent(BackupLossyList<BackupReplyTemplateDTO>.self, forKey: .replyTemplates)?.elements ?? []
    }
}

struct BackupReplyTemplateDTO: Codable, Equatable, Sendable {
    var id: String
    var accountId: String
    var title: String
    var body: String
    var createdAt: Date
    var updatedAt: Date

    init(_ template: ReplyTemplateModel) {
        id = template.id
        accountId = template.accountId
        title = template.title
        body = template.body
        createdAt = template.createdAt
        updatedAt = template.updatedAt
    }
}
