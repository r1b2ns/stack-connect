import Foundation

extension Notification.Name {
    /// A Google Play app was pinned, unpinned, hidden or shown outside its
    /// list (the app detail's toolbar). `object` is the account id
    /// (`String`): the account's app list re-reads its flags, so it shows the
    /// change and never saves its stale copy over it.
    static let googlePlayAppFlagsDidChange = Notification.Name("StackConnect.googlePlayAppFlagsDidChange")
}

/// Writes the user's pin (`isFavorite`) and hidden (`isArchived`) flags of
/// one app into its account's cached app list (`[GooglePlayAppItem]` under
/// `GooglePlayAppItem.cacheKey`) — the same storage the Google Play app list
/// reads, sorts (Pinned on top) and filters (hidden ones under Hidden Apps).
///
/// The list is one stored array: the read-modify-write runs through
/// `LegacyPlayListWrites`, like the Stores screens' writes.
struct GooglePlayAppFlagStore: Sendable {

    enum WriteError: Error, Equatable {
        /// The account's stored list doesn't hold the app.
        case appNotInList
    }

    private let storage: PersistentStorable

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    /// Sets the given flags of `packageName` in `accountId`'s list and returns
    /// the stored item. A `nil` flag is left as stored.
    @discardableResult
    func write(
        packageName: String,
        accountId: String,
        isFavorite: Bool? = nil,
        isArchived: Bool? = nil
    ) async throws -> GooglePlayAppItem {
        let key = GooglePlayAppItem.cacheKey(accountId: accountId)
        let box = ItemBox()
        try await LegacyPlayListWrites.shared.run { [storage] in
            var items = try await storage.fetch([GooglePlayAppItem].self, id: key) ?? []
            guard let index = items.firstIndex(where: { $0.packageName == packageName }) else {
                throw WriteError.appNotInList
            }
            if let isFavorite { items[index].isFavorite = isFavorite }
            if let isArchived { items[index].isArchived = isArchived }
            try await storage.save(items, id: key)
            await box.set(items[index])
        }
        guard let item = await box.item else { throw WriteError.appNotInList }
        return item
    }
}

/// Carries the written item out of the serialized write.
private actor ItemBox {
    var item: GooglePlayAppItem?
    func set(_ item: GooglePlayAppItem) { self.item = item }
}
