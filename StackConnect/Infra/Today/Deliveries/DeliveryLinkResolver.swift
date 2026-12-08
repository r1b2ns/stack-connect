import Foundation

/// A store app the device knows (synced App Store apps, cached Google Play
/// app lists): what a repository can be linked to.
struct DeliveryCatalogApp: Hashable, Sendable {
    let store: DeliveryApp.Store
    let accountId: String
    let appId: String
    let name: String
    /// Bundle ID or package name.
    let identifier: String
    var iconUrl: String?
    var platform: String?

    var deliveryApp: DeliveryApp {
        DeliveryApp(store: store, accountId: accountId, appId: appId, name: name, iconUrl: iconUrl, platform: platform)
    }
}

/// Which store apps a repository delivers to (plan `today.md` §7 rules 2
/// and 4). Pure.
///
/// - A repository linked in a project delivers to the store apps linked in
///   the same project (App Store, Google Play, Firebase apps), named by the
///   link's nickname when it has one (one brand of a white label).
/// - A repository in no project delivers only to the apps it matches by the
///   suggestion engine's strong rule: the repository is named like the app
///   (`ProjectSuggestionEngine.RepositoryMatch.exact`), or like the last
///   component of its bundle ID / package name, optionally followed by the
///   store's platform word ("amperia-ios" for `com.northwind.amperia` on the
///   App Store, "amperia-android" on Google Play).
/// - Otherwise it delivers nowhere: its runs stay plain pipeline cards.
enum DeliveryLinkResolver {

    struct Link: Hashable, Sendable {
        let kind: DeliveryLinkKind
        let apps: [DeliveryApp]
    }

    /// Words a repository name adds to an app's identifier, per store.
    static func platformWords(for store: DeliveryApp.Store) -> Set<String> {
        switch store {
        case .testFlight:      return ["ios", "app", "mobile", "swift", "apple"]
        case .googlePlay:      return ["android", "app", "mobile", "kotlin"]
        case .appDistribution: return []
        }
    }

    /// - Parameters:
    ///   - firebaseAccountIds: the Firebase accounts still stored (a link to
    ///     a Firebase app of a deleted account is ignored).
    static func link(
        for repository: CodeRepository,
        projects: [ProjectModel],
        catalog: [DeliveryCatalogApp],
        firebaseAccountIds: Set<String> = []
    ) -> Link? {
        let containing = projects.filter { project in
            project.links.contains { link in
                guard case let .repository(_, host, path) = link.item else { return false }
                return host == repository.host && path.caseInsensitiveCompare(repository.fullPath) == .orderedSame
            }
        }
        if let first = containing.first {
            var apps: [DeliveryApp] = []
            for project in containing {
                for link in project.links {
                    guard let app = app(for: link, in: project, catalog: catalog, firebaseAccountIds: firebaseAccountIds),
                          !apps.contains(where: { $0.key == app.key }) else { continue }
                    apps.append(app)
                }
            }
            guard !apps.isEmpty else { return nil }
            return Link(kind: .project(name: first.name), apps: apps)
        }
        let matched = catalog.filter { isStrongMatch(repository: repository, app: $0) }.map(\.deliveryApp)
        guard !matched.isEmpty else { return nil }
        return Link(kind: .strongMatch, apps: matched)
    }

    private static func app(for link: ProjectLink, in project: ProjectModel, catalog: [DeliveryCatalogApp],
                            firebaseAccountIds: Set<String>) -> DeliveryApp? {
        let nickname = link.nickname?.trimmingCharacters(in: .whitespaces)
        func named(_ app: DeliveryApp) -> DeliveryApp {
            var app = app
            if let nickname, !nickname.isEmpty { app.name = nickname }
            return app
        }
        switch link.item {
        case let .appStoreApp(accountId, appId):
            return catalog.first { $0.store == .testFlight && $0.accountId == accountId && $0.appId == appId }.map { named($0.deliveryApp) }
        case let .googlePlayApp(accountId, packageName):
            return catalog.first { $0.store == .googlePlay && $0.accountId == accountId && $0.appId == packageName }.map { named($0.deliveryApp) }
        case let .firebaseApp(accountId, projectId, appId):
            guard firebaseAccountIds.contains(accountId) else { return nil }
            let platform = firebasePlatform(appId: appId)
            let name = platform.map { "\(project.name) (\($0))" } ?? project.name
            return named(DeliveryApp(store: .appDistribution, accountId: accountId, appId: appId, name: name,
                                     platform: platform?.uppercased(), firebaseProjectId: projectId))
        case .firebaseProject, .repository, .unknown:
            return nil
        }
    }

    /// "ios" / "android" / "web": the third segment of a Firebase App ID.
    static func firebasePlatform(appId: String) -> String? {
        let segments = appId.split(separator: ":")
        guard segments.count >= 4 else { return nil }
        return String(segments[2])
    }

    /// The strong rule (rule 4).
    static func isStrongMatch(repository: CodeRepository, app: DeliveryCatalogApp) -> Bool {
        let names = [repository.name, String(repository.fullPath.split(separator: "/").last ?? "")]
        if ProjectSuggestionEngine.repositoryMatch(repositoryNames: names, appName: app.name, identifiers: []) == .exact {
            return true
        }
        guard let last = ProjectSuggestionEngine.baseIdentifier(app.identifier).split(separator: ".").last else { return false }
        let key = ProjectSuggestionEngine.compactName(String(last))
        guard key.count >= ProjectSuggestionEngine.minimumContainedNameLength else { return false }
        let words = platformWords(for: app.store)
        return names.contains { name in
            let compact = ProjectSuggestionEngine.compactName(name)
            if compact == key { return true }
            guard compact.hasPrefix(key) else { return false }
            return words.contains(String(compact.dropFirst(key.count)))
        }
    }
}
