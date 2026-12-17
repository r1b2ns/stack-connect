import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Inventory

/// What the stored accounts hold that a project can link, read from the same
/// caches the accounts' own screens fill (offline-first, no network):
/// - App Store Connect: the synced apps (`AppModel`), as App List shows them;
/// - Google Play: the cached app list (`[GooglePlayAppItem]`,
///   `googleplay-apps.<accountId>`), as Google Play App List shows it;
/// - Firebase: the projects recorded each time a Firebase project list
///   loads (`FirebaseAnalyticsWidgetSnapshot`, App Group), since Firebase
///   projects are not persisted by the sync;
/// - GitHub, GitLab, Azure DevOps: the repository list
///   (`CodeRepositoryListCache`, `coderepos.<accountId>`).
///
/// Each list is narrowed to the account's scope (`allowsApp`,
/// `allowsRepository`), as the account screens narrow theirs.
struct StackProjectInventory {
    /// Every stored account, by name.
    var accounts: [AccountModel] = []
    /// The accounts were read from storage. `false` when the read failed:
    /// `accounts` is then empty but says nothing (no dangling-link cleanup).
    var hasReadAccounts = false
    var appStoreApps: [String: [AppModel]] = [:]
    var googlePlayApps: [String: [GooglePlayAppItem]] = [:]
    var firebaseProjects: [String: [FirebaseProjectModel]] = [:]
    var repositories: [String: [CodeRepository]] = [:]
    /// Repositories the user hid (`CodeRepositoryAnnotationStore`), per
    /// account: left out of the picker, still shown when already linked.
    var archivedRepositoryIds: [String: Set<String>] = [:]
    /// Repositories the user favorited in their account's list
    /// (`CodeRepositoryAnnotationStore`), per account (`CodeRepository.id`).
    var favoriteRepositoryIds: [String: Set<String>] = [:]

    var accountIds: Set<String> { Set(accounts.map(\.id)) }

    /// Whether `item` is a favorite in its own list (App Store and Google
    /// Play apps, repositories), the app-wide favorite the lists pin on top.
    /// Firebase projects have none: only a project can pin them.
    func isFavoriteInItsList(_ item: StackProjectItem) -> Bool {
        switch item {
        case .appStoreApp(let accountId, let appId):
            return appStoreApps[accountId]?.first { $0.id == appId }?.isFavorite ?? false
        case .googlePlayApp(let accountId, let packageName):
            return googlePlayApps[accountId]?.first { $0.packageName == packageName }?.isFavorite ?? false
        case .repository(let accountId, let host, let path):
            guard let repository = repositories[accountId]?.first(where: { $0.host == host && $0.fullPath == path }) else { return false }
            return favoriteRepositoryIds[accountId]?.contains(repository.id) ?? false
        case .firebaseProject, .unknown:
            return false
        }
    }

    func account(id: String) -> AccountModel? {
        accounts.first { $0.id == id }
    }

    /// Replaces an account's Firebase projects (a live load).
    mutating func setFirebaseProjects(_ projects: [FirebaseProjectModel], accountId: String) {
        firebaseProjects[accountId] = projects
            .filter { !$0.projectId.isEmpty && $0.projectId != "–" }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }
}

// MARK: - Resolved item

/// A linked item as the project screen shows it.
struct StackProjectResolvedItem: Identifiable, Hashable {
    let item: StackProjectItem
    let account: AccountModel
    let title: String
    /// Bundle ID, package name, project ID or repository path.
    let detail: String?
    let iconURL: URL?
    /// Where a tap goes: the item's normal screen. `nil` when the item is
    /// not in its account's cached list and its screen can't be built
    /// without it (a repository needs its host id).
    let route: HomeRoute?
    /// The item isn't in its account's cached list (never loaded, removed or
    /// out of the account's scope): shown with its identifier.
    let isMissingFromCache: Bool
    /// A repository's visibility, read from its account's cached list.
    /// `nil` for other items and for a repository missing from the cache:
    /// the row then shows no lock (never a guess).
    var repositoryVisibility: CodeRepositoryVisibility? = nil

    var id: StackProjectItem { item }

    var provider: ProviderType { account.providerType }

    /// The row shows the privacy lock after the title.
    var isPrivateRepository: Bool { repositoryVisibility.showsPrivacyLock }
}

extension StackProjectInventory {

    /// `item` with its title, icon and destination; `nil` when its account
    /// is gone (or isn't of the item's kind) or the item is `.unknown`.
    func resolve(_ item: StackProjectItem) -> StackProjectResolvedItem? {
        guard let accountId = item.accountId,
              let account = account(id: accountId),
              let provider = item.provider,
              account.providerType == provider else { return nil }
        switch item {
        case .appStoreApp(_, let appId):
            let app = appStoreApps[accountId]?.first { $0.id == appId }
            let resolved = app ?? AppModel(id: appId, name: appId, bundleId: "", accountId: accountId)
            return StackProjectResolvedItem(
                item: item, account: account, title: resolved.name,
                detail: app?.bundleId, iconURL: app?.iconUrl.flatMap(URL.init(string:)),
                route: .appDetail(app: resolved, account: account), isMissingFromCache: app == nil
            )
        case .googlePlayApp(_, let packageName):
            let app = googlePlayApps[accountId]?.first { $0.packageName == packageName }
            let resolved = app ?? GooglePlayAppItem(id: packageName, packageName: packageName, title: nil, isManuallyAdded: false)
            return StackProjectResolvedItem(
                item: item, account: account, title: resolved.displayName,
                detail: packageName, iconURL: app?.iconURL,
                route: .googlePlayAppDetail(app: resolved, account: account), isMissingFromCache: app == nil
            )
        case .firebaseProject(_, let projectId):
            let project = firebaseProjects[accountId]?.first { $0.projectId == projectId }
            let resolved = project ?? FirebaseProjectModel(id: projectId, displayName: projectId, projectId: projectId)
            return StackProjectResolvedItem(
                item: item, account: account, title: resolved.displayName,
                detail: projectId, iconURL: nil,
                route: .firebaseProjectDetail(project: resolved, account: account), isMissingFromCache: project == nil
            )
        case .repository(_, let host, let path):
            let repository = repositories[accountId]?.first { $0.host == host && $0.fullPath == path }
            let fallbackName = String(path.split(separator: "/").last ?? Substring(path))
            return StackProjectResolvedItem(
                item: item, account: account, title: repository?.name ?? fallbackName,
                detail: path, iconURL: nil,
                route: repository.map { .codeRepositoryDetail(repository: $0, account: account) },
                isMissingFromCache: repository == nil,
                repositoryVisibility: repository?.visibility
            )
        case .unknown:
            return nil
        }
    }
}

// MARK: - Candidates

/// One item the picker offers.
struct StackProjectCandidate: Identifiable, Hashable {
    let item: StackProjectItem
    let title: String
    /// Bundle ID, package name, project ID or repository path.
    let detail: String?
    let iconURL: URL?
    /// A repository's visibility (`nil` for other items).
    var repositoryVisibility: CodeRepositoryVisibility? = nil

    var id: StackProjectItem { item }

    /// The row shows the privacy lock after the title.
    var isPrivateRepository: Bool { repositoryVisibility.showsPrivacyLock }
}

/// The items of one account, a section of the picker.
struct StackProjectCandidateSection: Identifiable, Hashable {

    enum State: Hashable {
        case loaded
        /// Firebase: the account's projects are loading live. Any other
        /// account just added from the picker: its first sync is running.
        case loading
        /// Firebase: the live load failed.
        case failed(String)
    }

    let account: AccountModel
    var candidates: [StackProjectCandidate]
    var state: State = .loaded

    var id: String { account.id }
    var provider: ProviderType { account.providerType }

    /// "App Store Connect · Acme Inc."
    var title: String {
        "\(account.providerType.displayName) · \(account.name)"
    }
}

extension StackProjectInventory {

    /// Every account with its linkable items: App Store Connect accounts
    /// first, then Google Play, Firebase, GitHub, GitLab and Azure DevOps
    /// (the accounts lists' order); accounts by name, items by name.
    /// Archived (hidden) apps and repositories are left out.
    func candidateSections() -> [StackProjectCandidateSection] {
        let ordered = accounts.sorted { lhs, rhs in
            let left = AccountWizardConfig.displayOrder(lhs.providerType)
            let right = AccountWizardConfig.displayOrder(rhs.providerType)
            if left != right { return left < right }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return ordered.map { account in
            StackProjectCandidateSection(account: account, candidates: candidates(of: account))
        }
    }

    func candidates(of account: AccountModel) -> [StackProjectCandidate] {
        let id = account.id
        switch account.providerType {
        case .apple:
            return (appStoreApps[id] ?? [])
                .filter { !$0.isArchived }
                .map {
                    StackProjectCandidate(item: .appStoreApp(accountId: id, appId: $0.id), title: $0.name,
                                          detail: $0.bundleId, iconURL: $0.iconUrl.flatMap(URL.init(string:)))
                }
        case .googlePlay:
            return (googlePlayApps[id] ?? [])
                .filter { !$0.isArchived }
                .map {
                    StackProjectCandidate(item: .googlePlayApp(accountId: id, packageName: $0.packageName),
                                          title: $0.displayName, detail: $0.packageName, iconURL: $0.iconURL)
                }
        case .firebase:
            return (firebaseProjects[id] ?? []).map {
                StackProjectCandidate(item: .firebaseProject(accountId: id, projectId: $0.projectId),
                                      title: $0.displayName, detail: $0.projectId, iconURL: nil)
            }
        case .github, .gitlab, .azureDevOps:
            let archived = archivedRepositoryIds[id] ?? []
            return (repositories[id] ?? [])
                .filter { !archived.contains($0.id) }
                .map {
                    StackProjectCandidate(item: .repository(accountId: id, host: $0.host, path: $0.fullPath),
                                          title: $0.name, detail: $0.fullPath, iconURL: nil,
                                          repositoryVisibility: $0.visibility)
                }
        }
    }
}

// MARK: - Loading

/// Reads the inventory from storage (never the network).
@MainActor
protocol StackProjectInventoryLoading {
    func load() async -> StackProjectInventory
}

@MainActor
struct StackProjectInventoryLoader: StackProjectInventoryLoading {

    private let storage: PersistentStorable
    /// The Firebase projects recorded by the Firebase project lists.
    private let firebaseProjects: @MainActor () -> [FirebaseAnalyticsWidgetProject]

    init(
        storage: PersistentStorable,
        firebaseProjects: @escaping @MainActor () -> [FirebaseAnalyticsWidgetProject] = {
            FirebaseAnalyticsWidgetSnapshotStore.load()?.projects ?? []
        }
    ) {
        self.storage = storage
        self.firebaseProjects = firebaseProjects
    }

    func load() async -> StackProjectInventory {
        var inventory = StackProjectInventory()
        let stored: [AccountModel]
        do {
            stored = try await storage.fetchAll(AccountModel.self)
            inventory.hasReadAccounts = true
        } catch {
            Log.print.error("[Projects] Failed to read the accounts: \(error.localizedDescription, privacy: .public)")
            stored = []
        }
        let accounts = stored.map { account -> AccountModel in
            var account = account
            account.fillMissingRules()
            return account
        }
        inventory.accounts = accounts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let byName: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
        let accountsById = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        if accounts.contains(where: { $0.providerType == .apple }) {
            let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
            for (accountId, accountApps) in Dictionary(grouping: apps, by: \.accountId) {
                guard let account = accountsById[accountId], account.providerType == .apple else { continue }
                inventory.appStoreApps[accountId] = accountApps
                    .filter { account.allowsApp(bundleId: $0.bundleId) }
                    .sorted { byName($0.name, $1.name) }
            }
        }

        let recordedFirebase = accounts.contains(where: { $0.providerType == .firebase }) ? firebaseProjects() : []
        let annotations = CodeRepositoryAnnotationStore(storage: storage)
        for account in accounts {
            switch account.providerType {
            case .apple:
                continue
            case .googlePlay:
                let list = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))) ?? []
                inventory.googlePlayApps[account.id] = list
                    .filter { account.allowsApp(bundleId: $0.packageName) }
                    .sorted { byName($0.displayName, $1.displayName) }
            case .firebase:
                let projects = recordedFirebase
                    .filter { $0.accountId == account.id }
                    .map { FirebaseProjectModel(id: $0.projectId, displayName: $0.displayName, projectId: $0.projectId) }
                inventory.setFirebaseProjects(projects, accountId: account.id)
            case .github, .gitlab, .azureDevOps:
                let cache = await CodeRepositoryListCache.stored(accountId: account.id, storage: storage)
                inventory.repositories[account.id] = (cache?.repositories ?? [])
                    .filter(account.allowsRepository)
                    .sorted { byName($0.name, $1.name) }
                let flags = await Self.repositoryAnnotations(annotations, accountId: account.id)
                inventory.archivedRepositoryIds[account.id] = Set(flags.filter { $0.value.isArchived }.keys)
                inventory.favoriteRepositoryIds[account.id] = Set(flags.filter { $0.value.isFavorite }.keys)
            }
        }
        return inventory
    }

    /// The account's repository annotations; none when they can't be read
    /// (best effort: they only narrow the picker and pin favorites).
    private static func repositoryAnnotations(_ store: CodeRepositoryAnnotationStore, accountId: String) async -> [String: RecordAnnotation] {
        do {
            return try await store.annotations(accountId: accountId)
        } catch {
            Log.print.error("[Projects] Repository annotations unread: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }
}

// MARK: - New accounts (sync)

/// Fills the caches of accounts just added (App Store Connect and Google Play
/// app lists, code host repository lists): the picker's "Add Account" would
/// otherwise show an empty section until the account is opened once.
@MainActor
protocol StackProjectAccountSyncing {
    /// Returns once a sync that started after the call has finished.
    func syncNewAccounts() async
}

/// The app sync (`SyncService`), which writes those caches. A follow-up run:
/// a sync already in flight started before the account was saved.
@MainActor
struct LiveStackProjectAccountSync: StackProjectAccountSyncing {
    func syncNewAccounts() async {
        await SyncService.shared.requestFollowUpSync(mode: .full, trigger: .foreground, screen: .projectItemPicker).value
    }
}

// MARK: - Firebase (live)

enum StackProjectFirebaseLoadingError: Error, Equatable {
    case missingCredentials
}

/// Loads a Firebase account's projects live, through the same service as the
/// Firebase project list. Used by the picker only when nothing is cached for
/// the account (the list was never opened).
@MainActor
protocol StackProjectFirebaseLoading {
    func projects(of account: AccountModel) async throws -> [FirebaseProjectModel]
}

@MainActor
final class LiveStackProjectFirebaseLoader: StackProjectFirebaseLoading {

    private let keychain: KeyStorable
    private let googleAuth: any GoogleAuthServicing
    private let recorder: FirebaseAnalyticsWidgetRecording

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        recorder: FirebaseAnalyticsWidgetRecording? = nil
    ) {
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.keychain = keychain
        self.googleAuth = googleAuth
        self.recorder = recorder ?? FirebaseAnalyticsWidgetRefresher(storage: storage, keychain: keychain, googleAuth: googleAuth)
    }

    func projects(of account: AccountModel) async throws -> [FirebaseProjectModel] {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)"),
              let provider = BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
        else {
            throw StackProjectFirebaseLoadingError.missingCredentials
        }
        let projects = try await FirebaseProjectsService.fetchAll(provider: provider, account: account)
        // Recorded like the Firebase project list does, so the project
        // screen finds their names offline next time.
        await recorder.recordProjects(projects, account: account)
        Log.print.info("[Projects] Loaded \(projects.count) Firebase projects for the picker")
        return projects
    }
}
