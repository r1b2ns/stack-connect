import Foundation

/// Clears the favorite an item has in its own list (App Store and Google Play
/// app lists, a code host's repository list): "Unfavorite" on a project's
/// item that is in Favorites because its list pins it.
@MainActor
protocol StackProjectListFavoritesWriting {
    /// Unfavorites `item` in its own list. No change for an item that has no
    /// list favorite (Firebase projects) or is missing from `inventory`.
    func clearListFavorite(of item: StackProjectItem, in inventory: StackProjectInventory) async throws
}

/// `StackProjectListFavoritesWriting` over the lists' own storage, the same
/// writes as their Favorite swipe: `AppModel` (`"{accountId}.{appId}"`), the
/// Google Play list (`GooglePlayAppItem.cacheKey`), the repository
/// annotations (`CodeRepositoryAnnotationStore`).
@MainActor
struct StackProjectListFavoritesWriter: StackProjectListFavoritesWriting {

    private let storage: PersistentStorable

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    func clearListFavorite(of item: StackProjectItem, in inventory: StackProjectInventory) async throws {
        switch item {
        case .appStoreApp(let accountId, let appId):
            guard var app = inventory.appStoreApps[accountId]?.first(where: { $0.id == appId }), app.isFavorite else { return }
            app.isFavorite = false
            try await storage.save(app, id: "\(accountId).\(app.id)")
        case .googlePlayApp(let accountId, let packageName):
            // The stored list, not the inventory's (narrowed to the account's scope).
            let key = GooglePlayAppItem.cacheKey(accountId: accountId)
            guard var apps = try await storage.fetch([GooglePlayAppItem].self, id: key),
                  let index = apps.firstIndex(where: { $0.packageName == packageName }),
                  apps[index].isFavorite else { return }
            apps[index].isFavorite = false
            try await storage.save(apps, id: key)
        case .repository(let accountId, let host, let path):
            guard let repository = inventory.repositories[accountId]?.first(where: { $0.host == host && $0.fullPath == path }) else { return }
            try await CodeRepositoryAnnotationStore(storage: storage).setFavorite(false, repository: repository, accountId: accountId)
        case .firebaseProject, .unknown:
            return
        }
    }
}
