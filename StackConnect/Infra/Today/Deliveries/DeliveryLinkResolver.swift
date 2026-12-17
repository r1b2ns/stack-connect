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

/// Which store apps a repository delivers to (plan `today.md` §7 rule 4).
/// Pure.
///
/// - A repository delivers to the apps it matches by the strong rule: the
///   repository is named like the app (`AppRepositoryNameMatching`), or like
///   the last component of its bundle ID / package name, optionally followed
///   by the store's platform word ("amperia-ios" for `com.northwind.amperia`
///   on the App Store, "amperia-android" on Google Play).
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

    static func link(for repository: CodeRepository, catalog: [DeliveryCatalogApp]) -> Link? {
        let matched = catalog.filter { isStrongMatch(repository: repository, app: $0) }.map(\.deliveryApp)
        guard !matched.isEmpty else { return nil }
        return Link(kind: .strongMatch, apps: matched)
    }

    /// The strong rule (rule 4).
    static func isStrongMatch(repository: CodeRepository, app: DeliveryCatalogApp) -> Bool {
        let names = [repository.name, String(repository.fullPath.split(separator: "/").last ?? "")]
        if AppRepositoryNameMatching.isExactNameMatch(repositoryNames: names, appName: app.name) {
            return true
        }
        guard let last = AppRepositoryNameMatching.baseIdentifier(app.identifier).split(separator: ".").last else { return false }
        let key = AppRepositoryNameMatching.compactName(String(last))
        guard key.count >= AppRepositoryNameMatching.minimumContainedNameLength else { return false }
        let words = platformWords(for: app.store)
        return names.contains { name in
            let compact = AppRepositoryNameMatching.compactName(name)
            if compact == key { return true }
            guard compact.hasPrefix(key) else { return false }
            return words.contains(String(compact.dropFirst(key.count)))
        }
    }
}
