import Foundation

// MARK: - Selection

/// What the user chose to put in a backup.
struct BackupSelection: Equatable, Sendable {
    var sections: Set<BackupSection>
    /// The accounts to export; `nil` means every account. Also narrows the
    /// account-scoped data of the other sections (annotations, push, code
    /// repositories, reply templates) to those accounts.
    var accountIds: Set<String>?

    init(sections: Set<BackupSection> = BackupSection.defaultExportSelection, accountIds: Set<String>? = nil) {
        self.sections = sections
        self.accountIds = accountIds
    }

    /// Every section, every account.
    static let everything = BackupSelection(sections: Set(BackupSection.allCases))
}

// MARK: - Snapshot

/// A built payload and what the export screen tells the user about it.
struct BackupSnapshot: Equatable, Sendable {
    let payload: BackupPayload
    let summary: BackupExportSummary
}

/// What went into the backup, and what couldn't (plan §6.6).
struct BackupExportSummary: Equatable, Sendable {
    /// Accounts written to the file (personal logins included).
    var exportedAccountIds: [String] = []
    /// Accounts written without credentials, marked "Sign in again" (D3).
    var personalLoginAccountIds: [String] = []
    /// Accounts left out: no credentials stored ("1 account can't go in the
    /// backup").
    var missingCredentialAccountIds: [String] = []
    /// Projects whose photo file was missing: exported with initials
    /// ("1 project icon not found, it will use the initials").
    var missingProjectPhotoCount = 0
}

enum BackupSnapshotError: Error, Equatable {
    /// Stored data couldn't be read (storage or the Authenticator keychain).
    case readFailed
}

// MARK: - Push hooks

/// Where the builder reads the hooks turned on in Settings › Push (the App
/// Group directories). Only account + app ids (and Google Play's apps and
/// categories) are taken from them: never a hook id, URL or secret.
@MainActor
struct BackupPushHookSources {
    var appStore: () async -> [AppStoreHookEntry]
    var appStoreRevenue: () async -> [AppStoreRevenueHookEntry]
    var googlePlayRevenue: () async -> [GooglePlayRevenueHookEntry]

    /// No hooks (the unit tests' default).
    static let none = BackupPushHookSources(appStore: { [] }, appStoreRevenue: { [] }, googlePlayRevenue: { [] })

    /// The app's directories.
    static var live: BackupPushHookSources {
        BackupPushHookSources(
            appStore: { await AppStoreHookStore().entries() },
            appStoreRevenue: { await AppStoreRevenueHookStore().entries() },
            googlePlayRevenue: { await GooglePlayRevenueHookStore().entries() }
        )
    }
}

// MARK: - Protocol

@MainActor
protocol BackupSnapshotBuilding {
    /// Reports each step it reads (`BackupExportStep`, the reading ones).
    func build(_ selection: BackupSelection, passwordProtected: Bool,
               progress: BackupExportProgressHandler?) async throws -> BackupSnapshot
}

extension BackupSnapshotBuilding {
    func build(_ selection: BackupSelection, passwordProtected: Bool) async throws -> BackupSnapshot {
        try await build(selection, passwordProtected: passwordProtected, progress: nil)
    }
}

// MARK: - Implementation

/// Reads storage, keychain and preferences and builds the `BackupPayload` of
/// a `BackupSelection` (plan `full-backup.md` §3, §5.1). Writes nothing.
///
/// Only what §3.1 lists is read: never the device-bound data of §3.3 (push
/// relay identity, tokens, hook ids and URLs, StoreKit bookkeeping), caches
/// (apart from the favorite / archived flags taken out of the `AppModel` and
/// `GooglePlayAppItem` rows) nor `featureFlag.*` values.
///
/// `@MainActor` because `KeyStorable` is not `Sendable` (same reasoning as
/// `AccountExporter`).
@MainActor
struct BackupSnapshotBuilder: BackupSnapshotBuilding {

    private let storage: PersistentStorable
    private let credentialsReader: BackupCredentialsReading
    /// The app's preferences (`UserDefaultsStorable`).
    private let preferences: KeyStorable
    private let collapseStore: AccountGroupCollapseStoring
    private let iconStore: StackProjectIconFileStoring
    private let authenticatorStore: AuthenticatorStoring
    private let pushHooks: BackupPushHookSources
    private let appVersion: String
    private let now: () -> Date

    init(
        storage: PersistentStorable,
        credentialsReader: BackupCredentialsReading,
        preferences: KeyStorable,
        collapseStore: AccountGroupCollapseStoring,
        iconStore: StackProjectIconFileStoring,
        authenticatorStore: AuthenticatorStoring,
        pushHooks: BackupPushHookSources = .none,
        appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.credentialsReader = credentialsReader
        self.preferences = preferences
        self.collapseStore = collapseStore
        self.iconStore = iconStore
        self.authenticatorStore = authenticatorStore
        self.pushHooks = pushHooks
        self.appVersion = appVersion
        self.now = now
    }

    func build(_ selection: BackupSelection, passwordProtected: Bool,
               progress: BackupExportProgressHandler?) async throws -> BackupSnapshot {
        let wants = selection.sections
        var summary = BackupExportSummary()

        let storedAccounts = try await read { try await storage.fetchAll(AccountModel.self) }
            .sorted { $0.createdAt < $1.createdAt }
        let selectedAccounts = storedAccounts.filter { selection.accountIds?.contains($0.id) ?? true }

        var sections = BackupSections()

        // Accounts first: the accounts that make it into the file scope the
        // account-scoped data of the other sections.
        var scopeAccounts = selectedAccounts
        if wants.contains(.accounts) {
            progress?(.started(.accounts))
            let accounts = buildAccounts(selectedAccounts, summary: &summary)
            sections.accounts = accounts
            let exported = Set(accounts.map(\.account.id))
            scopeAccounts = selectedAccounts.filter { exported.contains($0.id) }
            progress?(.finished(.accounts, count: accounts.count))
        }
        let scopeIds = Set(scopeAccounts.map(\.id))

        // In the order of `BackupExportStep`.
        if wants.contains(.projects) {
            progress?(.started(.projects))
            let projects = try await buildProjects(summary: &summary)
            sections.projects = projects
            progress?(.finished(.projects, count: projects.projects.count, secondCount: projects.groups.count))
        }
        if wants.contains(.home) {
            progress?(.started(.home))
            let home = try await buildHome()
            sections.home = home
            progress?(.finished(.home, count: (home.nowLayout?.widgets.count ?? 0) + (home.widgetConfigurations?.count ?? 0)))
        }
        if wants.contains(.annotations) || wants.contains(.codeRepositories) {
            progress?(.started(.favorites))
            let (recordAnnotations, repositoryAnnotations) = try await readRecordAnnotations(accounts: scopeAccounts)
            if wants.contains(.annotations) {
                sections.annotations = try await buildAnnotations(records: recordAnnotations, accounts: scopeAccounts)
            }
            if wants.contains(.codeRepositories) {
                sections.codeRepositories = repositoryAnnotations
            }
            progress?(.finished(.favorites, count: BackupPreviewCounts(sections: sections).favorites))
        }
        if wants.contains(.push) {
            progress?(.started(.push))
            let push = try await buildPush(scopeIds: scopeIds)
            sections.push = push
            progress?(.finished(.push, count: push.watchedRepositories.count, secondCount: push.alertCategories?.count ?? 0))
        }
        if wants.contains(.authenticator) {
            progress?(.started(.authenticator))
            let codes = try buildAuthenticator()
            sections.authenticator = codes
            progress?(.finished(.authenticator, count: codes.count))
        }
        if wants.contains(.preferences) {
            progress?(.started(.preferences))
            let preferences = try await buildPreferences(scopeIds: scopeIds)
            sections.preferences = preferences
            progress?(.finished(.preferences, count: preferences.replyTemplates.count))
        }

        let payload = BackupPayload(
            createdAt: now(),
            appVersion: appVersion,
            passwordProtected: passwordProtected,
            sections: sections,
            // Always, whatever the selection (only a known value).
            profile: preferences.string(forKey: OnboardingProfile.storageKey)
                .flatMap(OnboardingProfile.init(rawValue:))?.rawValue
        )
        let sectionCount = payload.includedSections.count
        let exportedCount = summary.exportedAccountIds.count
        let leftOutCount = summary.missingCredentialAccountIds.count
        Log.print.info("[Backup] Built a backup: \(sectionCount) sections, \(exportedCount) accounts, \(leftOutCount) left out")
        return BackupSnapshot(payload: payload, summary: summary)
    }

    // MARK: - Accounts

    private func buildAccounts(_ accounts: [AccountModel], summary: inout BackupExportSummary) -> [BackupAccountDTO] {
        accounts.compactMap { account in
            switch credentialsReader.credentials(for: account) {
            case .credentials(let credentials):
                summary.exportedAccountIds.append(account.id)
                return BackupAccountDTO(account: BackupAccountModelDTO(account), credentials: credentials, needsSignIn: false)
            case .personalLogin:
                summary.exportedAccountIds.append(account.id)
                summary.personalLoginAccountIds.append(account.id)
                return BackupAccountDTO(account: BackupAccountModelDTO(account), credentials: nil, needsSignIn: true)
            case .missing:
                summary.missingCredentialAccountIds.append(account.id)
                return nil
            }
        }
    }

    // MARK: - Projects

    private func buildProjects(summary: inout BackupExportSummary) async throws -> BackupProjectsDTO {
        let groups = try await read { try await storage.fetchAll(StackProjectGroup.self) }
            .sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }
        let projects = try await read { try await storage.fetchAll(StackProject.self) }
            .sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }

        var icons: [String: BackupProjectPhotoDTO] = [:]
        let projectDTOs = projects.map { project -> BackupProjectDTO in
            let icon: BackupProjectIconDTO?
            switch project.icon {
            case nil:
                icon = nil
            case .initials:
                icon = .initials
            case .symbol(let name):
                icon = .symbol(name)
            case .app(let item):
                icon = .app(item)
            case .photo(let fileName):
                if let data = try? Data(contentsOf: iconStore.url(for: fileName)), !data.isEmpty {
                    icons[project.id.uuidString] = BackupProjectPhotoDTO(type: .detect(data), data: data)
                    icon = .photo
                } else {
                    // The file is gone on this device: the project keeps a
                    // valid icon instead of a broken one (plan §3.2).
                    summary.missingProjectPhotoCount += 1
                    icon = .initials
                }
            }
            return BackupProjectDTO(project, icon: icon)
        }
        let missingPhotos = summary.missingProjectPhotoCount
        if missingPhotos > 0 {
            Log.print.notice("[Backup] \(missingPhotos) project photo(s) not found, exported with initials")
        }
        return BackupProjectsDTO(groups: groups.map(BackupProjectGroupDTO.init), projects: projectDTOs, icons: icons)
    }

    // MARK: - Home

    private func buildHome() async throws -> BackupHomeDTO {
        let nowLayout = try await read { try await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId) }
        let widgets: [HomeWidgetConfiguration]? = preferences.object(forKey: HomeViewModel.widgetsStorageKey)
        return BackupHomeDTO(
            nowLayout: nowLayout,
            widgetConfigurations: widgets,
            collapsedAccountGroupIds: collapseStore.collapsedGroupIds().sorted()
        )
    }

    // MARK: - Annotations

    /// The `annotation.record` rows of `accounts`: the code repositories'
    /// (`code.repository`) apart from the others.
    private func readRecordAnnotations(
        accounts: [AccountModel]
    ) async throws -> ([BackupRecordAnnotationDTO], [BackupCodeRepositoryDTO]) {
        let decoder = JSONDecoder()
        var records: [BackupRecordAnnotationDTO] = []
        var repositories: [BackupCodeRepositoryDTO] = []
        for account in accounts {
            let rows = try await read {
                try await storage.fetchRecords(typeName: RecordAnnotation.storageTypeName, accountId: account.id)
            }
            for row in rows {
                guard let annotation = try? decoder.decode(RecordAnnotation.self, from: row.payload) else { continue }
                if annotation.storageKey == CodeRepository.storageKey {
                    let prefix = "\(account.id)."
                    guard annotation.recordId.hasPrefix(prefix) else { continue }
                    repositories.append(BackupCodeRepositoryDTO(
                        accountId: account.id,
                        repositoryId: String(annotation.recordId.dropFirst(prefix.count)),
                        isFavorite: annotation.isFavorite,
                        isArchived: annotation.isArchived,
                        sortIndex: annotation.sortIndex
                    ))
                } else {
                    records.append(BackupRecordAnnotationDTO(annotation))
                }
            }
        }
        records.sort { ($0.accountId, $0.storageKey, $0.recordId) < ($1.accountId, $1.storageKey, $1.recordId) }
        repositories.sort { ($0.accountId, $0.repositoryId) < ($1.accountId, $1.repositoryId) }
        return (records, repositories)
    }

    private func buildAnnotations(
        records: [BackupRecordAnnotationDTO],
        accounts: [AccountModel]
    ) async throws -> BackupAnnotationsDTO {
        let scopeIds = Set(accounts.map(\.id))

        // App Store Connect apps: the flags live in the `AppModel` cache rows.
        let apps = try await read { try await storage.fetchAll(AppModel.self) }
            .filter { scopeIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.id) < ($1.accountId, $1.id) }
        var appFlags = apps
            .filter { $0.isFavorite || $0.isArchived }
            .map { BackupAppFlagsDTO(store: .appStore, accountId: $0.accountId, appId: $0.id, isFavorite: $0.isFavorite, isArchived: $0.isArchived) }

        // Google Play apps: one cached list per account.
        for account in accounts where account.providerType == .googlePlay {
            let items = try await read {
                try await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))
            } ?? []
            appFlags += items
                .filter { $0.isFavorite || $0.isArchived }
                .sorted { $0.packageName < $1.packageName }
                .map { BackupAppFlagsDTO(store: .googlePlay, accountId: account.id, appId: $0.packageName, isFavorite: $0.isFavorite, isArchived: $0.isArchived) }
        }

        let menuOrders = try await read { try await storage.fetchAll(FirebaseProjectMenuOrder.self) }
            .sorted { $0.projectId < $1.projectId }
            .map { BackupFirebaseMenuOrderDTO(projectId: $0.projectId, orderedItems: $0.orderedItems) }

        // Analytics report favorites / hidden, per App Store Connect app.
        let reports = apps.compactMap { app -> BackupAnalyticsReportsDTO? in
            let favorites: [String] = preferences.object(forKey: "analytics.favorites.\(app.id)") ?? []
            let hidden: [String] = preferences.object(forKey: "analytics.hidden.\(app.id)") ?? []
            guard !favorites.isEmpty || !hidden.isEmpty else { return nil }
            return BackupAnalyticsReportsDTO(appId: app.id, favorites: favorites, hidden: hidden)
        }

        return BackupAnnotationsDTO(records: records, appFlags: appFlags, firebaseMenuOrders: menuOrders, analyticsReports: reports)
    }

    // MARK: - Push

    /// Repository + scope, app ids, Google Play apps and categories only:
    /// hook ids, hook URLs and everything about the relay stay on this
    /// device.
    private func buildPush(scopeIds: Set<String>) async throws -> BackupPushDTO {
        let alertPreferences = try await read {
            try await storage.fetch(PushAlertPreferencesRecord.self, id: PushAlertPreferencesStore.storageId)
        }
        let releaseAlerts = try await read { try await storage.fetchAll(GooglePlayReleaseAlertsSetting.self) }
            .filter { scopeIds.contains($0.accountId) }
            .sorted { $0.accountId < $1.accountId }
            .map { BackupGooglePlayReleaseAlertsDTO(accountId: $0.accountId, isOn: $0.isOn) }
        let watched = try await read { try await storage.fetch(CIPushSubscriptionList.self, id: CIPushSubscriptionStore.storageId) }?
            .items
            .filter { scopeIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.repositoryId) < ($1.accountId, $1.repositoryId) }
            .map(BackupWatchedRepositoryDTO.init) ?? []
        let appStoreApps = await pushHooks.appStore()
            .filter { scopeIds.contains($0.accountId) }
            .map { BackupPushAppDTO(accountId: $0.accountId, appId: $0.appId) }
        let revenueApps = await pushHooks.appStoreRevenue()
            .filter { scopeIds.contains($0.accountId) }
            .map { BackupPushAppDTO(accountId: $0.accountId, appId: $0.appId) }
        let playRevenue = await pushHooks.googlePlayRevenue()
            .filter { scopeIds.contains($0.accountId) }
            .sorted { $0.accountId < $1.accountId }
            .map { entry in
                BackupGooglePlayRevenueDTO(
                    accountId: entry.accountId,
                    apps: entry.apps.map { BackupGooglePlayRevenueDTO.App(packageName: $0.packageName, name: $0.name) },
                    categories: entry.categories
                )
            }

        return BackupPushDTO(
            alertCategories: alertPreferences?.categories,
            googlePlayReleaseAlerts: releaseAlerts,
            watchedRepositories: watched,
            appStoreApps: Self.uniqueSorted(appStoreApps),
            appStoreRevenueApps: Self.uniqueSorted(revenueApps),
            googlePlayRevenue: playRevenue
        )
    }

    // MARK: - Authenticator

    private func buildAuthenticator() throws -> [BackupAuthenticatorAccountDTO] {
        do {
            return try authenticatorStore.loadAll().map(BackupAuthenticatorAccountDTO.init)
        } catch {
            Log.print.error("[Backup] Authenticator accounts not read: \(error.localizedDescription, privacy: .public)")
            throw BackupSnapshotError.readFailed
        }
    }

    // MARK: - Preferences

    private func buildPreferences(scopeIds: Set<String>) async throws -> BackupPreferencesDTO {
        let templates = try await read { try await storage.fetchAll(ReplyTemplateModel.self) }
            .filter { scopeIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.createdAt, $0.id) < ($1.accountId, $1.createdAt, $1.id) }
            .map(BackupReplyTemplateDTO.init)
        return BackupPreferencesDTO(
            preReviewChecklistEnabled: preferences.bool(forKey: AppSetting.preReviewChecklistEnabled.rawValue),
            analyticsEnabled: preferences.bool(forKey: AppSetting.analyticsEnabled.rawValue),
            appLockEnabled: preferences.bool(forKey: AppLockPreferences.Key.isEnabled),
            appLockInterval: preferences.int(forKey: AppLockPreferences.Key.interval),
            authenticatorHideCodes: preferences.bool(forKey: AuthenticatorPreferences.Key.hideCodes),
            authenticatorGroupByLinkedAccount: preferences.bool(forKey: AuthenticatorPreferences.Key.groupByLinkedAccount),
            networkAuditRetentionDays: preferences.int(forKey: NetworkAuditSettings.Key.retention),
            networkAuditFullBodies: preferences.bool(forKey: NetworkAuditSettings.Key.fullBodies),
            replyTemplates: templates
        )
    }

    // MARK: - Helpers

    private static func uniqueSorted(_ apps: [BackupPushAppDTO]) -> [BackupPushAppDTO] {
        Array(Set(apps)).sorted { ($0.accountId, $0.appId) < ($1.accountId, $1.appId) }
    }

    /// Runs a storage read; any failure becomes `BackupSnapshotError.readFailed`
    /// (logged without values).
    private func read<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            Log.print.error("[Backup] A storage read failed: \(error.localizedDescription, privacy: .public)")
            throw BackupSnapshotError.readFailed
        }
    }
}
