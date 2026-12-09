import Foundation

/// The Stores cache and the user's annotations, for the screens and the sync:
/// reads the normalized Stores records through `NormalizedStore` (with the
/// account's scope) and favorites / archived through `AnnotationStore`.
/// Never talks to a store: the records are written by the Rust core
/// (`StoresSyncing` → `SwiftDataBlobStore`).
///
/// Favorites and archived also live in the legacy models (`AppModel`,
/// `GooglePlayAppItem`), which the per-store screens read while the
/// `accountCategories` flag is OFF. The first time an app is shown its
/// annotation is seeded from them (once), and every toggle writes them too,
/// so turning the flag OFF keeps the user's state.
struct StoresRepository: Sendable {

    private let storage: PersistentStorable
    private let records: NormalizedStore
    private let annotationStore: AnnotationStore
    private let legacy: StoresLegacyStore

    init(storage: PersistentStorable) {
        self.storage = storage
        self.records = NormalizedStore(storage: storage)
        self.annotationStore = AnnotationStore(storage: storage)
        self.legacy = StoresLegacyStore(storage: storage)
    }

    // MARK: - Apps

    /// The account's apps the scope allows, by name.
    func apps(account: AccountModel) async throws -> [StoreApp] {
        let scope = StoresScope(account: account)
        return try await records.fetchAll(StoreApp.self, accountId: account.id)
            .filter(scope.allows)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func app(id: String) async throws -> StoreApp? {
        try await records.fetch(StoreApp.self, id: id)
    }

    // MARK: - Per-app records

    /// `app`'s cached records of type `Record`, sorted by id.
    func records<Record: StoresPerAppRecord>(_ type: Record.Type, of app: StoreApp) async throws -> [Record] {
        try await records.fetchAll(Record.self, accountId: app.origin.accountId)
            .filter { $0.appExternalId == app.origin.externalId }
    }

    // MARK: - Team

    func team(accountId: String) async throws -> [TeamMember] {
        try await records.fetchAll(TeamMember.self, accountId: accountId)
    }

    // MARK: - Pruning

    /// Drops the stored apps the account's scope excludes, then every per-app
    /// record whose app is no longer stored. The core prunes per-app records
    /// only for the apps of a run, so an app that left keeps them otherwise.
    ///
    /// Google Play apps added by package name are never stored as a
    /// `StoreApp` (the store's app list doesn't return them, and the core
    /// prunes the apps it didn't return): their per-app records are kept as
    /// long as the per-store list holds them.
    ///
    /// Deletes exactly the ids to drop, never re-writes what it keeps, so a
    /// record the core writes meanwhile is never lost.
    func pruneOrphans(account: AccountModel) async throws {
        let scope = StoresScope(account: account)
        let stored = try await records.fetchAll(StoreApp.self, accountId: account.id)
        let excluded = stored.filter { !scope.allows($0) }
        try await records.remove(StoreApp.self, ids: Set(excluded.map(\.id)))

        var appIds = Set(stored.filter(scope.allows).map(\.origin.externalId))
        if account.providerType == .googlePlay {
            appIds.formUnion(await legacy.manualPackageNames(accountId: account.id).filter(scope.allows(identifier:)))
        }
        try await prune(StoreRelease.self, keeping: appIds, accountId: account.id)
        try await prune(StoreBuild.self, keeping: appIds, accountId: account.id)
        try await prune(TesterGroup.self, keeping: appIds, accountId: account.id)
        try await prune(StoreListing.self, keeping: appIds, accountId: account.id)
    }

    private func prune<Record: StoresPerAppRecord>(_ type: Record.Type, keeping appIds: Set<String>, accountId: String) async throws {
        let stored = try await records.fetchAll(Record.self, accountId: accountId)
        let orphans = stored.filter { !appIds.contains($0.appExternalId) }.map(\.id)
        try await records.remove(Record.self, ids: Set(orphans))
    }

    // MARK: - Annotations

    /// The favorite / archived state of `apps`, keyed by `StoreApp.id`.
    ///
    /// While an app has a legacy model (`AppModel`, `GooglePlayAppItem`) the
    /// legacy flags are the source of truth, read on every load: the per-store
    /// screens (flag OFF) and their syncs write only them. The annotation
    /// mirrors them (re-saved when it drifted, in one batch) and is the
    /// fallback for an app without a legacy model.
    func annotations(for apps: [StoreApp], accountId: String) async throws -> [String: RecordAnnotation] {
        var annotations = try await annotationStore.annotations(for: StoreApp.self, accountId: accountId)
        let legacyFlags = await legacy.flags(of: apps)
        var drifted: [RecordAnnotation] = []
        for app in apps {
            guard let flags = legacyFlags[app.id] else { continue }
            let current = annotations[app.id]
            var merged = current ?? RecordAnnotation(storageKey: StoreApp.storageKey, recordId: app.id, accountId: app.origin.accountId)
            merged.isFavorite = flags.isFavorite
            merged.isArchived = flags.isArchived
            if current?.isFavorite != merged.isFavorite || current?.isArchived != merged.isArchived {
                drifted.append(merged)
            }
            annotations[app.id] = merged
        }
        if !drifted.isEmpty {
            for saved in try await annotationStore.save(drifted) {
                annotations[saved.recordId] = saved
            }
        }
        return annotations
    }

    /// Sets `app`'s favorite flag in its annotation and its legacy model.
    @discardableResult
    func setFavorite(_ isFavorite: Bool, app: StoreApp) async throws -> RecordAnnotation {
        let annotation = try await annotationStore.update(app) { $0.isFavorite = isFavorite }
        await legacy.write(app: app, isFavorite: isFavorite)
        return annotation
    }

    /// Sets `app`'s archived flag in its annotation and its legacy model.
    @discardableResult
    func setArchived(_ isArchived: Bool, app: StoreApp) async throws -> RecordAnnotation {
        let annotation = try await annotationStore.update(app) { $0.isArchived = isArchived }
        await legacy.write(app: app, isArchived: isArchived)
        return annotation
    }
}

// MARK: - Legacy models

/// Reads and writes the per-store models the screens use while the
/// `accountCategories` flag is OFF: `AppModel` (App Store Connect, keyed
/// `"<accountId>.<appId>"`) and the cached `[GooglePlayAppItem]` list of a
/// Google Play account.
struct StoresLegacyStore: Sendable {

    let storage: PersistentStorable

    /// The legacy favorite / archived flags of `apps`, keyed by `StoreApp.id`;
    /// an app without a legacy model is left out. One read per store.
    func flags(of apps: [StoreApp]) async -> [String: (isFavorite: Bool, isArchived: Bool)] {
        var result: [String: (isFavorite: Bool, isArchived: Bool)] = [:]
        let appleIds = Set(apps.filter { $0.origin.provider == .apple }.map(\.id))
        if !appleIds.isEmpty {
            let models = (try? await storage.fetchAll(AppModel.self)) ?? []
            for model in models {
                let id = StoreApp.storeAppId(accountId: model.accountId, appExternalId: model.id)
                if appleIds.contains(id) { result[id] = (model.isFavorite, model.isArchived) }
            }
        }
        let playApps = apps.filter { $0.origin.provider == .googlePlay }
        for accountId in Set(playApps.map(\.origin.accountId)) {
            let items = Dictionary(await playItems(accountId: accountId).map { ($0.packageName, $0) }, uniquingKeysWith: { first, _ in first })
            for app in playApps where app.origin.accountId == accountId {
                if let item = items[app.origin.externalId] { result[app.id] = (item.isFavorite, item.isArchived) }
            }
        }
        return result
    }

    /// The legacy favorite / archived flags of `app`, `nil` when it has no
    /// legacy model.
    func flags(of app: StoreApp) async -> (isFavorite: Bool, isArchived: Bool)? {
        await flags(of: [app])[app.id]
    }

    /// The package names a Google Play account's per-store list holds as
    /// added by hand (never returned by the store's app list).
    func manualPackageNames(accountId: String) async -> Set<String> {
        Set(await playItems(accountId: accountId).filter(\.isManuallyAdded).map(\.packageName))
    }

    /// Writes the given flags into `app`'s legacy model. An app without one
    /// is left alone (logged): the per-store list creates it on its next sync.
    /// A value that is already there is not written again.
    ///
    /// The Google Play list is one stored array: its read-modify-write runs
    /// through `LegacyPlayListWrites`, so two writes of this app never
    /// overwrite each other.
    func write(app: StoreApp, isFavorite: Bool? = nil, isArchived: Bool? = nil) async {
        do {
            switch app.origin.provider {
            case .apple:
                guard var model = await appModel(of: app) else {
                    Log.print.info("[Stores] No AppModel for \(app.id, privacy: .public); legacy flags not written")
                    return
                }
                let before = model
                if let isFavorite { model.isFavorite = isFavorite }
                if let isArchived { model.isArchived = isArchived }
                guard model.isFavorite != before.isFavorite || model.isArchived != before.isArchived else { return }
                try await storage.save(model, id: app.id)
            case .googlePlay:
                try await LegacyPlayListWrites.shared.run { [storage] in
                    let key = GooglePlayAppItem.cacheKey(accountId: app.origin.accountId)
                    var items = (try? await storage.fetch([GooglePlayAppItem].self, id: key)) ?? []
                    guard let index = items.firstIndex(where: { $0.packageName == app.origin.externalId }) else {
                        Log.print.info("[Stores] No Google Play list item for \(app.id, privacy: .public); legacy flags not written")
                        return
                    }
                    let before = items[index]
                    if let isFavorite { items[index].isFavorite = isFavorite }
                    if let isArchived { items[index].isArchived = isArchived }
                    guard items[index] != before else { return }
                    try await storage.save(items, id: key)
                }
            case .firebase, .github, .gitlab, .azureDevOps:
                return
            }
        } catch {
            Log.print.error("[Stores] Legacy flags of \(app.id, privacy: .public) not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The App Store Connect `AppModel` of `app` (same key: `StoreApp.id`).
    func appModel(of app: StoreApp) async -> AppModel? {
        guard app.origin.provider == .apple else { return nil }
        return try? await storage.fetch(AppModel.self, id: app.id)
    }

    /// The icon the per-store lists show for `app` (`AppModel.iconUrl`, the
    /// cached Play list item's store icon); `nil` when none is cached.
    func iconURL(of app: StoreApp) async -> URL? {
        switch app.origin.provider {
        case .apple:
            return await appModel(of: app)?.iconUrl.flatMap(URL.init(string:))
        case .googlePlay:
            return await playItems(accountId: app.origin.accountId).first { $0.packageName == app.origin.externalId }?.iconURL
        case .firebase, .github, .gitlab, .azureDevOps:
            return nil
        }
    }

    /// The cached Google Play app list of an account.
    func playItems(accountId: String) async -> [GooglePlayAppItem] {
        (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: accountId))) ?? []
    }

    /// The `AppModel` the App Store Connect screens open for `app`: the
    /// stored one, else one built from the record.
    func appModelForLinks(of app: StoreApp) async -> AppModel {
        if let stored = await appModel(of: app) { return stored }
        return AppModel(
            id: app.origin.externalId,
            name: app.name,
            bundleId: app.identifier,
            platform: app.details?.appStore?.rawPlatform,
            accountId: app.origin.accountId
        )
    }

    /// The `GooglePlayAppItem` the Google Play screens open for `app`: the
    /// cached one, else one built from the record.
    func playItemForLinks(of app: StoreApp) async -> GooglePlayAppItem {
        if let item = await playItems(accountId: app.origin.accountId).first(where: { $0.packageName == app.origin.externalId }) {
            return item
        }
        return GooglePlayAppItem(id: app.origin.externalId, packageName: app.origin.externalId, title: app.name, isManuallyAdded: false)
    }
}

/// Serializes the Stores screens' read-modify-writes of a Google Play
/// account's cached app list (`[GooglePlayAppItem]`, one stored array), so two
/// of them never overwrite each other's change.
actor LegacyPlayListWrites {
    static let shared = LegacyPlayListWrites()

    private var tail: Task<Void, Error>?

    func run(_ operation: @escaping @Sendable () async throws -> Void) async throws {
        let previous = tail
        let task = Task {
            _ = await previous?.result
            try await operation()
        }
        tail = task
        try await task.value
    }
}
