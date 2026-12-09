import Foundation

/// Why a link can't be shown as a live item.
enum ProjectLinkUnavailability: Hashable, Sendable {
    /// The account was removed (links of a deleted account are removed by the
    /// cascade; this covers anything left behind).
    case accountRemoved
    /// The account no longer lists the item (deleted, archived away, out of
    /// the account's scope).
    case itemRemoved
    /// The service isn't supported by this version.
    case serviceNotSupported

    var message: String {
        switch self {
        case .accountRemoved:
            return String(localized: "The account was removed", comment: "Projects: why a linked item is unavailable.")
        case .itemRemoved:
            return String(localized: "No longer in the account", comment: "Projects: why a linked item is unavailable.")
        case .serviceNotSupported:
            return String(localized: "Not supported yet", comment: "Projects: why a linked item (e.g. a repository) is unavailable.")
        }
    }
}

/// A status line of a linked item, e.g. "1.4.0 · Ready for Sale".
struct ProjectLinkStatus: Hashable, Sendable {
    let text: String
    let color: AppStoreStateColor
}

/// What the project screens show for one link.
struct ProjectLinkInfo: Identifiable, Hashable {
    let link: ProjectLink
    let service: ProjectLinkService?
    /// The item's name, or its stored id when the name isn't known.
    let title: String
    /// "service · account", e.g. "App Store Connect · Acme Inc.".
    let subtitle: String
    let iconURL: URL?
    let status: ProjectLinkStatus?
    /// `nil` when available.
    let unavailability: ProjectLinkUnavailability?
    /// A third line: a repository's full path, e.g. "acme/stack-ios".
    var detail: String?

    var id: UUID { link.id }
    var isAvailable: Bool { unavailability == nil }
}

// MARK: - Protocol

/// Turns `LinkedItemRef`s into display info, from persisted data only (plus
/// the Firebase catalog the caller loaded). Never talks to a service.
protocol ProjectLinkResolving: Sendable {
    /// One info per visible link (unknown links are left out), in order.
    func resolve(_ links: [ProjectLink], firebase: FirebaseCatalog) async -> [ProjectLinkInfo]
    /// The stored Firebase accounts `links` point at (to load their projects live).
    func firebaseAccounts(in links: [ProjectLink]) async -> [AccountModel]
}

// MARK: - Implementation

/// Reads the stored accounts, App Store apps (`AppModel`), cached Google Play
/// app lists (`[GooglePlayAppItem]`), the code host accounts' repository lists
/// (`CodeRepositoryListCache`) and, for Firebase, the given catalog merged
/// with the Growth cache.
///
/// Availability: a missing account always makes the link unavailable. An App
/// Store or Google Play item, or a repository, missing from storage is
/// unavailable. A Firebase
/// item is unavailable only when a **live** list of its account doesn't have
/// it; otherwise (offline, not loaded yet) it shows its stored id.
struct ProjectLinkResolver: ProjectLinkResolving {

    private let storage: PersistentStorable

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    func resolve(_ links: [ProjectLink], firebase: FirebaseCatalog) async -> [ProjectLinkInfo] {
        let visible = links.filter { $0.item.service != nil }
        guard !visible.isEmpty else { return [] }
        let context = await loadContext(for: visible, firebase: firebase)
        return visible.map { resolve($0, context: context) }
    }

    func firebaseAccounts(in links: [ProjectLink]) async -> [AccountModel] {
        let ids = Set(links.compactMap { link -> String? in
            switch link.item {
            case .firebaseProject(let accountId, _), .firebaseApp(let accountId, _, _): return accountId
            default: return nil
            }
        })
        guard !ids.isEmpty else { return [] }
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        return accounts
            .filter { ids.contains($0.id) && $0.providerType == .firebase }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Context

    private struct Context {
        var accounts: [String: AccountModel] = [:]
        /// Keyed by `"<accountId>.<appId>"`.
        var appStoreApps: [String: AppModel] = [:]
        /// Keyed by account id, then package name.
        var googlePlayApps: [String: [String: GooglePlayAppItem]] = [:]
        var firebase = FirebaseCatalog.empty
        /// Keyed by the repository link.
        var repositories: [LinkedItemRef: ProjectRepositoryEntry] = [:]
    }

    /// Reads only what the links need: apps when there is an App Store link,
    /// one Play list per linked Play account, the Growth cache of the linked
    /// Firebase accounts.
    private func loadContext(for links: [ProjectLink], firebase: FirebaseCatalog) async -> Context {
        var context = Context()
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        context.accounts = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let items = links.map(\.item)
        if items.contains(where: { if case .appStoreApp = $0 { return true } else { return false } }) {
            let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
            context.appStoreApps = Dictionary(apps.map { ("\($0.accountId).\($0.id)", $0) }, uniquingKeysWith: { first, _ in first })
        }

        var playAccountIds = Set<String>()
        var firebaseAccountIds = Set<String>()
        for item in items {
            switch item {
            case .googlePlayApp(let accountId, _):
                playAccountIds.insert(accountId)
            case .firebaseProject(let accountId, _), .firebaseApp(let accountId, _, _):
                firebaseAccountIds.insert(accountId)
            default:
                break
            }
        }
        for accountId in playAccountIds where context.accounts[accountId] != nil {
            let list = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: accountId))) ?? []
            context.googlePlayApps[accountId] = Dictionary(list.map { ($0.packageName, $0) }, uniquingKeysWith: { first, _ in first })
        }

        let firebaseAccounts = firebaseAccountIds.compactMap { context.accounts[$0] }
        var catalog = await FirebaseCatalog.cached(for: firebaseAccounts, storage: storage)
        for account in firebaseAccounts where firebase.isLive(accountId: account.id) {
            catalog.setLive(firebase.projects(of: account.id), accountId: account.id)
        }
        for account in firebaseAccounts where !firebase.isLive(accountId: account.id) && catalog.projects(of: account.id).isEmpty {
            catalog.addCached(firebase.projects(of: account.id), accountId: account.id)
        }
        context.firebase = catalog

        let repositories = await ProjectRepositoryCatalog.entries(for: items, storage: storage, accounts: context.accounts)
        context.repositories = Dictionary(repositories.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        return context
    }

    // MARK: - One link

    private func resolve(_ link: ProjectLink, context: Context) -> ProjectLinkInfo {
        let item = link.item
        let service = item.service
        let account = item.accountId.flatMap { context.accounts[$0] }
        let subtitle = Self.subtitle(service: service, accountName: account?.name)
        let fallbackTitle = link.nickname ?? item.itemIdentifier ?? ""

        func info(
            title: String? = nil,
            iconURL: URL? = nil,
            status: ProjectLinkStatus? = nil,
            unavailability: ProjectLinkUnavailability? = nil,
            detail: String? = nil
        ) -> ProjectLinkInfo {
            ProjectLinkInfo(
                link: link,
                service: service,
                title: link.nickname ?? title ?? fallbackTitle,
                subtitle: subtitle,
                iconURL: iconURL,
                status: status,
                unavailability: unavailability,
                detail: detail
            )
        }

        guard let account else {
            if case .repository(_, _, let path) = item {
                return info(title: context.repositories[item]?.fallbackName, unavailability: .accountRemoved, detail: path)
            }
            return info(unavailability: .accountRemoved)
        }

        switch item {
        case .appStoreApp(let accountId, let appId):
            guard let app = context.appStoreApps["\(accountId).\(appId)"] else {
                return info(unavailability: .itemRemoved)
            }
            return info(title: app.name, iconURL: app.iconUrl.flatMap(URL.init(string:)), status: Self.status(of: app))

        case .googlePlayApp(let accountId, let packageName):
            guard let app = context.googlePlayApps[accountId]?[packageName] else {
                return info(unavailability: .itemRemoved)
            }
            return info(title: app.displayName, iconURL: app.iconURL)

        case .firebaseProject(_, let projectId):
            if let project = context.firebase.project(accountId: account.id, projectId: projectId) {
                return info(title: project.displayName)
            }
            return context.firebase.isLive(accountId: account.id) ? info(unavailability: .itemRemoved) : info()

        case .firebaseApp(_, let projectId, let appId):
            let project = context.firebase.project(accountId: account.id, projectId: projectId)
            if let app = project?.apps.first(where: { $0.appId == appId }) {
                return info(title: app.displayName)
            }
            if project == nil, context.firebase.isLive(accountId: account.id) {
                return info(unavailability: .itemRemoved)
            }
            return info()

        case .repository(_, _, let path):
            let entry = context.repositories[item]
            guard let repository = entry?.repository, account.allowsRepository(repository) else {
                return info(title: entry?.fallbackName, unavailability: .itemRemoved, detail: path)
            }
            return info(
                title: repository.name,
                status: Self.status(of: repository, summary: entry?.summary),
                detail: repository.fullPath
            )

        case .unknown:
            return info(unavailability: .serviceNotSupported)
        }
    }

    // MARK: - Formatting

    static func subtitle(service: ProjectLinkService?, accountName: String?) -> String {
        [service?.displayName, accountName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// "main · Passed": the default branch and, when the repository list
    /// loaded it, the latest run's status on it. `nil` for an empty
    /// repository without a run.
    static func status(of repository: CodeRepository, summary: CodeRepositorySummary?) -> ProjectLinkStatus? {
        let run = summary?.latestRun?.status
        let text = [repository.defaultBranch, run?.title]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        guard !text.isEmpty else { return nil }
        return ProjectLinkStatus(text: text, color: run?.linkStatusColor ?? .gray)
    }

    /// "1.4.0 · Ready for Sale", or the state alone.
    static func status(of app: AppModel) -> ProjectLinkStatus? {
        guard let state = app.appStoreState else { return nil }
        let text = [app.versionString, state.displayName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return ProjectLinkStatus(text: text, color: state.color)
    }
}

extension CodePipelineStatus {
    /// The color of a repository link's status line.
    var linkStatusColor: AppStoreStateColor {
        switch self {
        case .succeeded:                       return .green
        case .failed:                          return .red
        case .running, .queued:                return .blue
        case .cancelled, .skipped, .neutral:   return .gray
        }
    }
}
