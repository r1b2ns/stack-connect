import Foundation

/// One item the user can link to a project.
struct ProjectLinkCandidate: Identifiable, Hashable {
    let item: LinkedItemRef
    let title: String
    /// Bundle ID, package name, project ID or repository path.
    let detail: String?
    let iconURL: URL?

    var id: LinkedItemRef { item }
}

/// The candidates of one account, a section of the linking step.
struct ProjectLinkCandidateSection: Identifiable, Hashable {
    let accountId: String
    let accountName: String
    let service: ProjectLinkService
    var candidates: [ProjectLinkCandidate]
    /// Firebase: the live list is loading.
    var isLoading = false
    /// Firebase: the live list failed (the cached projects, if any, stay).
    var errorMessage: String?

    var id: String { accountId }

    /// "App Store Connect · Acme Inc."
    var title: String {
        ProjectLinkResolver.subtitle(service: service, accountName: accountName)
    }
}

// MARK: - Protocol

/// What the linking step offers, from persisted data: App Store apps, cached
/// Google Play app lists, the Firebase projects of the catalog and the code
/// host accounts' repository lists (`CodeRepositoryListCache`). Never talks
/// to a service (the ViewModel loads Firebase projects live).
///
/// Code hosts follow `FeatureFlags.showsProvider(_:accounts:)` by
/// construction: repositories only come from stored code host accounts, so
/// with a host's flag OFF and none of its accounts nothing of it shows.
protocol ProjectLinkCandidatesLoading: Sendable {
    /// Every account with its candidates, App Store first, then Google Play,
    /// then Firebase, then GitHub, GitLab and Azure DevOps (one section per
    /// account); accounts by name. Archived apps and repositories are left
    /// out.
    func sections(firebase: FirebaseCatalog) async -> [ProjectLinkCandidateSection]
    /// The stored Firebase accounts (to load their projects live).
    func firebaseAccounts() async -> [AccountModel]
    /// Every stored account (for `FeatureFlags.showsProvider(_:accounts:)`).
    func accounts() async -> [AccountModel]
    /// What `ProjectSuggestionEngine` matches over, from storage: the App
    /// Store apps and cached Google Play lists (archived apps left out), the
    /// cached Firebase projects with their apps and the code host accounts'
    /// repositories (archived ones left out). The caller completes the Firebase part live
    /// (`ProjectSuggestionFirebaseLoader`).
    func suggestionInventory() async -> ProjectSuggestionInventory
}

// MARK: - Implementation

struct ProjectLinkCandidatesLoader: ProjectLinkCandidatesLoading {

    private let storage: PersistentStorable

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    func accounts() async -> [AccountModel] {
        (try? await storage.fetchAll(AccountModel.self)) ?? []
    }

    func firebaseAccounts() async -> [AccountModel] {
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        return Self.sortedByName(accounts.filter { $0.providerType == .firebase })
    }

    func suggestionInventory() async -> ProjectSuggestionInventory {
        let accounts = Self.sortedByName((try? await storage.fetchAll(AccountModel.self)) ?? [])
        let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
        let accountsById = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let firebaseAccounts = accounts.filter { $0.providerType == .firebase }
        let cachedFirebase = await FirebaseCatalog.cached(for: firebaseAccounts, storage: storage)

        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = apps.filter { app in
            guard !app.isArchived, let account = accountsById[app.accountId], account.providerType == .apple else { return false }
            return account.allowsApp(bundleId: app.bundleId)
        }
        for account in accounts where account.providerType == .googlePlay {
            let list = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))) ?? []
            inventory.googlePlayApps += list
                .filter { !$0.isArchived }
                .map { ProjectSuggestionInventory.GooglePlayApp(accountId: account.id, app: $0) }
        }
        for account in firebaseAccounts {
            inventory.firebaseProjects += cachedFirebase.projects(of: account.id)
        }
        for account in accounts where account.providerType.codeHost != nil {
            inventory.repositories += await ProjectRepositoryCatalog.repositories(of: account, storage: storage, excludingArchived: true).map {
                ProjectSuggestionInventory.Repository(accountId: account.id, host: $0.host, path: $0.fullPath, name: $0.name)
            }
        }
        return inventory
    }

    func sections(firebase: FirebaseCatalog) async -> [ProjectLinkCandidateSection] {
        let accounts = Self.sortedByName((try? await storage.fetchAll(AccountModel.self)) ?? [])
        let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
        let appsByAccount = Dictionary(grouping: apps.filter { !$0.isArchived }, by: \.accountId)
        let cachedFirebase = await FirebaseCatalog.cached(for: accounts.filter { $0.providerType == .firebase }, storage: storage)

        var appStore: [ProjectLinkCandidateSection] = []
        var googlePlay: [ProjectLinkCandidateSection] = []
        var firebaseSections: [ProjectLinkCandidateSection] = []
        var repositorySections: [CodeHostKind: [ProjectLinkCandidateSection]] = [:]

        for account in accounts {
            switch account.providerType {
            case .apple:
                let candidates = (appsByAccount[account.id] ?? [])
                    .filter { account.allowsApp(bundleId: $0.bundleId) }
                    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                    .map {
                        ProjectLinkCandidate(
                            item: .appStoreApp(accountId: account.id, appId: $0.id),
                            title: $0.name,
                            detail: $0.bundleId,
                            iconURL: $0.iconUrl.flatMap(URL.init(string:))
                        )
                    }
                appStore.append(ProjectLinkCandidateSection(accountId: account.id, accountName: account.name, service: .appStore, candidates: candidates))

            case .googlePlay:
                let list = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))) ?? []
                let candidates = list
                    .filter { !$0.isArchived }
                    .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
                    .map {
                        ProjectLinkCandidate(
                            item: .googlePlayApp(accountId: account.id, packageName: $0.packageName),
                            title: $0.displayName,
                            detail: $0.packageName,
                            iconURL: $0.iconURL
                        )
                    }
                googlePlay.append(ProjectLinkCandidateSection(accountId: account.id, accountName: account.name, service: .googlePlay, candidates: candidates))

            case .firebase:
                let projects = firebase.isLive(accountId: account.id) || cachedFirebase.projects(of: account.id).isEmpty
                    ? firebase.projects(of: account.id)
                    : cachedFirebase.projects(of: account.id)
                let candidates = Self.firebaseCandidates(projects, accountId: account.id)
                firebaseSections.append(ProjectLinkCandidateSection(accountId: account.id, accountName: account.name, service: .firebase, candidates: candidates))

            case .github, .gitlab, .azureDevOps:
                guard let host = account.providerType.codeHost else { continue }
                let candidates = await ProjectRepositoryCatalog.repositories(of: account, storage: storage, excludingArchived: true)
                    .map { Self.repositoryCandidate($0, accountId: account.id) }
                repositorySections[host, default: []].append(
                    ProjectLinkCandidateSection(accountId: account.id, accountName: account.name, service: .repository(host), candidates: candidates)
                )
            }
        }
        let repositories = CodeHostKind.allCases.flatMap { repositorySections[$0] ?? [] }
        return appStore + googlePlay + firebaseSections + repositories
    }

    /// A repository as a candidate: its name, with its full path as detail.
    static func repositoryCandidate(_ repository: CodeRepository, accountId: String) -> ProjectLinkCandidate {
        ProjectLinkCandidate(
            item: repository.linkedItemRef(accountId: accountId),
            title: repository.name,
            detail: repository.fullPath,
            iconURL: nil
        )
    }

    /// The Firebase projects of an account as candidates, by name.
    static func firebaseCandidates(_ projects: [FirebaseCatalogProject], accountId: String) -> [ProjectLinkCandidate] {
        projects
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            .map {
                ProjectLinkCandidate(
                    item: .firebaseProject(accountId: accountId, projectId: $0.projectId),
                    title: $0.displayName,
                    detail: $0.projectId,
                    iconURL: nil
                )
            }
    }

    private static func sortedByName(_ accounts: [AccountModel]) -> [AccountModel] {
        accounts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
