import Foundation

extension Notification.Name {
    /// Posted by `StackProjectStore` after every write that changed something,
    /// so the Home card, the projects list and an open project reload.
    static let stackProjectsDidChange = Notification.Name("stackProjectsDidChange")
}

enum StackProjectStoreError: Error, Equatable {
    /// The name is empty once trimmed.
    case emptyName
    /// No project (or group) is stored under that id (deleted meanwhile).
    case notFound
}

// MARK: - Protocol

/// The user's projects (flag `projects`): create, rename, link items, delete.
/// Local only: Codable documents in `PersistentStorable`.
protocol StackProjectStoring: Sendable {
    /// Every project, by `sortIndex` then creation date.
    func projects() async throws -> [StackProject]
    func project(id: UUID) async throws -> StackProject?
    /// Creates a project at the end of the list. `items` are deduped; the
    /// description is trimmed, `nil` when empty.
    @discardableResult
    func create(name: String, description: String?, appearance: StackProjectAppearance, items: [StackProjectItem]) async throws -> StackProject
    /// Renames the project, sets its description (trimmed, `nil` when empty)
    /// and replaces its known items with `items` (deduped). Items this
    /// version can't read (`.unknown`) are kept. `appearance` replaces the
    /// color and icon (`nil` keeps them); a photo it replaces is deleted.
    @discardableResult
    func update(id: UUID, name: String, description: String?, items: [StackProjectItem],
                appearance: StackProjectAppearance?) async throws -> StackProject
    /// Replaces the project's known items with `items` (deduped), keeping its
    /// name and its `.unknown` items ("Link Items" from the project screen).
    @discardableResult
    func updateItems(id: UUID, items: [StackProjectItem]) async throws -> StackProject
    /// Unlinks one item (and unfavorites it). Unlinking an item that isn't
    /// linked changes nothing.
    @discardableResult
    func removeItem(_ item: StackProjectItem, fromProject id: UUID) async throws -> StackProject
    /// Favorites or unfavorites one linked item of the project. An item that
    /// isn't linked can't be favorited.
    @discardableResult
    func setFavorite(_ item: StackProjectItem, isFavorite: Bool, inProject id: UUID) async throws -> StackProject
    func delete(id: UUID) async throws
    /// Removes every item of `accountId` from every project (account
    /// deletion cascade). Returns how many items were removed.
    @discardableResult
    func removeItems(ofAccount accountId: String) async throws -> Int
    /// Removes, from every project, the items whose account isn't one of
    /// `accountIds` (dangling links: the account was deleted while the
    /// cascade couldn't run). Unknown items without an account id stay.
    /// Returns how many items were removed.
    @discardableResult
    func removeItems(keepingAccounts accountIds: Set<String>) async throws -> Int

    // MARK: Groups

    /// Every group (section of the projects list), by `sortIndex` then
    /// creation date.
    func groups() async throws -> [StackProjectGroup]
    /// Creates a group at the end of the groups. The name is trimmed and
    /// capped; `.emptyName` when nothing is left.
    @discardableResult
    func createGroup(name: String) async throws -> StackProjectGroup
    /// Renames a group (`.notFound` when it is gone, `.emptyName` when blank).
    @discardableResult
    func renameGroup(id: UUID, name: String) async throws -> StackProjectGroup
    /// Deletes a group. Its projects become ungrouped, never deleted, in the
    /// same operation.
    func deleteGroup(id: UUID) async throws
    /// Orders the groups as `orderedIds`. Unknown ids are ignored; groups
    /// missing from it keep their relative order after the listed ones.
    func moveGroups(orderedIds: [UUID]) async throws
    /// Moves a project into a group (`nil`: ungrouped), at the end of it.
    /// `.notFound` when the project or the group is gone; no change when the
    /// project is already there.
    @discardableResult
    func moveProject(id: UUID, toGroup groupId: UUID?) async throws -> StackProject
}

extension StackProjectStoring {
    /// A project with a color and the default icon.
    @discardableResult
    func create(name: String, description: String?, color: StackProjectColor?, items: [StackProjectItem]) async throws -> StackProject {
        try await create(name: name, description: description, appearance: StackProjectAppearance(color: color), items: items)
    }

    /// Keeps the project's color and icon.
    @discardableResult
    func update(id: UUID, name: String, description: String?, items: [StackProjectItem]) async throws -> StackProject {
        try await update(id: id, name: name, description: description, items: items, appearance: nil)
    }

    /// A project without a description.
    @discardableResult
    func create(name: String, color: StackProjectColor?, items: [StackProjectItem]) async throws -> StackProject {
        try await create(name: name, description: nil, color: color, items: items)
    }

    /// A project without a color nor a description.
    @discardableResult
    func create(name: String, items: [StackProjectItem]) async throws -> StackProject {
        try await create(name: name, description: nil, color: nil, items: items)
    }
}

// MARK: - Implementation

/// `StackProjectStoring` over `PersistentStorable`. Its writes run one at a
/// time (`serialized`): an actor alone is reentrant at every storage `await`,
/// so an account deletion's `removeItems(ofAccount:)` racing an edit could
/// otherwise save the removed items back.
actor StackProjectStore: StackProjectStoring {

    private let storage: PersistentStorable
    private let notificationCenter: NotificationCenter
    private let now: @Sendable () -> Date
    /// Where project photos live: a photo replaced or whose project is
    /// deleted is deleted with it.
    private let iconFiles: StackProjectIconFileStoring
    /// The last operation queued: the next one waits for it.
    private var lastOperation: Task<Void, Never>?

    init(
        storage: PersistentStorable,
        notificationCenter: NotificationCenter = .default,
        now: @escaping @Sendable () -> Date = { Date() },
        iconFiles: StackProjectIconFileStoring = StackProjectIconFileStore.shared
    ) {
        self.storage = storage
        self.notificationCenter = notificationCenter
        self.now = now
        self.iconFiles = iconFiles
    }

    // MARK: Shared store

    @MainActor private static var sharedStore: StackProjectStore?
    @MainActor private static var sharedStorageId: ObjectIdentifier?

    /// The one store over the app's storage (`SwiftDataStorable.shared`), so
    /// every screen and the account deletion cascade queue on the same store.
    @MainActor
    static var shared: StackProjectStore {
        let storage: SwiftDataStorable = SwiftDataStorable.shared
        let storageId = ObjectIdentifier(storage)
        if let store = sharedStore, sharedStorageId == storageId { return store }
        let store = StackProjectStore(storage: storage)
        sharedStore = store
        sharedStorageId = storageId
        return store
    }

    /// `shared` when `storage` is the app's storage and `notificationCenter`
    /// the default one; a store of its own otherwise (tests inject theirs).
    @MainActor
    static func store(for storage: PersistentStorable, notificationCenter: NotificationCenter = .default) -> StackProjectStore {
        if notificationCenter === NotificationCenter.default,
           let appStorage = SwiftDataStorable.shared,
           (storage as AnyObject) === appStorage {
            return shared
        }
        return StackProjectStore(storage: storage, notificationCenter: notificationCenter)
    }

    // MARK: StackProjectStoring

    func projects() async throws -> [StackProject] {
        try await serialized { try await $0.unserializedProjects() }
    }

    func project(id: UUID) async throws -> StackProject? {
        try await serialized { try await $0.unserializedProject(id: id) }
    }

    @discardableResult
    func create(name: String, description: String?, appearance: StackProjectAppearance, items: [StackProjectItem]) async throws -> StackProject {
        let trimmed = try Self.validated(name)
        let description = StackProject.normalizedDescription(description)
        let createdAt = now()
        return try await serialized { store in
            let existing = try await store.unserializedProjects()
            let project = StackProject(
                name: trimmed,
                items: Self.deduped(items),
                createdAt: createdAt,
                sortIndex: (existing.map(\.sortIndex).max() ?? -1) + 1,
                color: appearance.color,
                description: description,
                icon: appearance.icon
            )
            try await store.storage.save(project, id: project.storageId)
            Log.print.info("[Projects] Created a project with \(project.items.count) items")
            store.didChange()
            return project
        }
    }

    @discardableResult
    func update(id: UUID, name: String, description: String?, items: [StackProjectItem],
                appearance: StackProjectAppearance?) async throws -> StackProject {
        let unchangedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !unchangedName.isEmpty else { throw StackProjectStoreError.emptyName }
        let trimmed = try Self.validated(name)
        let description = StackProject.normalizedDescription(description)
        return try await serialized { store in
            guard var project = try await store.unserializedProject(id: id) else { throw StackProjectStoreError.notFound }
            let unknown = project.items.filter(\.isUnknown)
            // A name longer than the cap, saved before it existed, is kept
            // until it is edited.
            project.name = unchangedName == project.name ? project.name : trimmed
            project.description = description
            project.items = Self.deduped(items.filter { !$0.isUnknown }) + unknown
            project.pruneFavorites()
            let replacedPhoto = project.photoFileName
            if let appearance {
                project.color = appearance.color
                project.icon = appearance.icon
            }
            try await store.storage.save(project, id: project.storageId)
            Log.print.info("[Projects] Saved a project with \(project.items.count) items")
            // Only once the project no longer points at it.
            if let replacedPhoto, replacedPhoto != project.photoFileName {
                store.iconFiles.delete(fileName: replacedPhoto)
            }
            store.didChange()
            return project
        }
    }

    @discardableResult
    func updateItems(id: UUID, items: [StackProjectItem]) async throws -> StackProject {
        try await modify(id: id) { project in
            let unknown = project.items.filter(\.isUnknown)
            project.items = Self.deduped(items.filter { !$0.isUnknown }) + unknown
            project.pruneFavorites()
        }
    }

    @discardableResult
    func removeItem(_ item: StackProjectItem, fromProject id: UUID) async throws -> StackProject {
        try await modify(id: id) { project in
            project.items.removeAll { $0 == item }
            project.pruneFavorites()
        }
    }

    @discardableResult
    func setFavorite(_ item: StackProjectItem, isFavorite: Bool, inProject id: UUID) async throws -> StackProject {
        try await modify(id: id) { project in
            if isFavorite {
                guard project.items.contains(item), !project.isFavorite(item) else { return }
                project.favoriteItems.append(item)
            } else {
                project.favoriteItems.removeAll { $0 == item }
            }
        }
    }

    func delete(id: UUID) async throws {
        try await serialized { store in
            let photo = try? await store.unserializedProject(id: id)?.photoFileName
            try await store.storage.delete(StackProject.self, id: StackProject.storageId(for: id))
            Log.print.info("[Projects] Deleted a project")
            if let photo {
                store.iconFiles.delete(fileName: photo)
            }
            store.didChange()
        }
    }

    @discardableResult
    func removeItems(ofAccount accountId: String) async throws -> Int {
        try await removeItems(where: { $0.accountId == accountId })
    }

    @discardableResult
    func removeItems(keepingAccounts accountIds: Set<String>) async throws -> Int {
        try await removeItems(where: { item in
            guard let accountId = item.accountId else { return false }
            return !accountIds.contains(accountId)
        })
    }

    // MARK: Groups

    func groups() async throws -> [StackProjectGroup] {
        try await serialized { try await $0.unserializedGroups() }
    }

    @discardableResult
    func createGroup(name: String) async throws -> StackProjectGroup {
        let trimmed = try Self.validated(name)
        let createdAt = now()
        return try await serialized { store in
            let existing = try await store.unserializedGroups()
            let group = StackProjectGroup(
                name: trimmed,
                createdAt: createdAt,
                sortIndex: (existing.map(\.sortIndex).max() ?? -1) + 1
            )
            try await store.storage.save(group, id: group.storageId)
            Log.print.info("[Projects] Created a group")
            store.didChange()
            return group
        }
    }

    @discardableResult
    func renameGroup(id: UUID, name: String) async throws -> StackProjectGroup {
        let trimmed = try Self.validated(name)
        return try await serialized { store in
            guard var group = try await store.unserializedGroup(id: id) else { throw StackProjectStoreError.notFound }
            guard group.name != trimmed else { return group }
            group.name = trimmed
            try await store.storage.save(group, id: group.storageId)
            Log.print.info("[Projects] Renamed a group")
            store.didChange()
            return group
        }
    }

    func deleteGroup(id: UUID) async throws {
        try await serialized { store in
            // Ungroup first: a failure leaves the group in place, so nothing
            // points at a deleted group because of this operation.
            var ungrouped = 0
            for var project in try await store.storage.fetchAll(StackProject.self) where project.groupId == id {
                project.groupId = nil
                try await store.storage.save(project, id: project.storageId)
                ungrouped += 1
            }
            let group = try await store.unserializedGroup(id: id)
            let existed = group != nil
            if existed {
                try await store.storage.delete(StackProjectGroup.self, id: StackProjectGroup.storageId(for: id))
            }
            guard existed || ungrouped > 0 else { return }
            Log.print.info("[Projects] Deleted a group, \(ungrouped) projects ungrouped")
            store.didChange()
        }
    }

    func moveGroups(orderedIds: [UUID]) async throws {
        try await serialized { store in
            let groups = try await store.unserializedGroups()
            let byId = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<UUID>()
            let listed = orderedIds.filter { byId[$0] != nil && seen.insert($0).inserted }.compactMap { byId[$0] }
            let ordered = listed + groups.filter { !seen.contains($0.id) }
            var changed = 0
            for (index, var group) in ordered.enumerated() where group.sortIndex != index {
                group.sortIndex = index
                try await store.storage.save(group, id: group.storageId)
                changed += 1
            }
            guard changed > 0 else { return }
            Log.print.info("[Projects] Reordered the groups")
            store.didChange()
        }
    }

    @discardableResult
    func moveProject(id: UUID, toGroup groupId: UUID?) async throws -> StackProject {
        try await serialized { store in
            guard var project = try await store.unserializedProject(id: id) else { throw StackProjectStoreError.notFound }
            guard project.groupId != groupId else { return project }
            if let groupId {
                let target = try await store.unserializedGroup(id: groupId)
                guard target != nil else { throw StackProjectStoreError.notFound }
            }
            let siblings = try await store.unserializedProjects().filter { $0.groupId == groupId && $0.id != id }
            project.groupId = groupId
            project.sortIndex = (siblings.map(\.sortIndex).max() ?? -1) + 1
            try await store.storage.save(project, id: project.storageId)
            Log.print.info("[Projects] Moved a project \(groupId == nil ? "out of its group" : "to a group", privacy: .public)")
            store.didChange()
            return project
        }
    }

    // MARK: - Helpers

    /// Reads the project, applies `change` and saves it when it changed.
    private func modify(id: UUID, _ change: @escaping @Sendable (inout StackProject) -> Void) async throws -> StackProject {
        try await serialized { store in
            guard var project = try await store.unserializedProject(id: id) else { throw StackProjectStoreError.notFound }
            let before = project
            change(&project)
            guard project != before else { return project }
            try await store.storage.save(project, id: project.storageId)
            Log.print.info("[Projects] Saved a project with \(project.items.count) items, \(project.favoriteItems.count) favorites")
            store.didChange()
            return project
        }
    }

    private func removeItems(where shouldRemove: @escaping @Sendable (StackProjectItem) -> Bool) async throws -> Int {
        try await serialized { store in
            var removed = 0
            for var project in try await store.storage.fetchAll(StackProject.self) {
                let before = project.items.count
                project.items.removeAll(where: shouldRemove)
                guard project.items.count != before else { continue }
                project.pruneFavorites()
                try await store.storage.save(project, id: project.storageId)
                removed += before - project.items.count
            }
            if removed > 0 {
                Log.print.info("[Projects] Removed \(removed) items of accounts that are gone")
                store.didChange()
            }
            return removed
        }
    }

    /// Runs `operation` after every operation queued before it has finished.
    /// The queue position is taken synchronously on the actor, so calls run
    /// in the order they reached the store. `operation` must only use the
    /// `unserialized…` helpers (a nested `serialized` call would wait on itself).
    private func serialized<Value: Sendable>(_ operation: @escaping @Sendable (StackProjectStore) async throws -> Value) async throws -> Value {
        let previous = lastOperation
        let task = Task<Value, Error> {
            await previous?.value
            return try await operation(self)
        }
        lastOperation = Task { _ = try? await task.value }
        return try await task.value
    }

    private func unserializedProjects() async throws -> [StackProject] {
        try await storage.fetchAll(StackProject.self).sorted(by: Self.listOrder)
    }

    private func unserializedProject(id: UUID) async throws -> StackProject? {
        try await storage.fetch(StackProject.self, id: StackProject.storageId(for: id))
    }

    private func unserializedGroups() async throws -> [StackProjectGroup] {
        try await storage.fetchAll(StackProjectGroup.self).sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private func unserializedGroup(id: UUID) async throws -> StackProjectGroup? {
        try await storage.fetch(StackProjectGroup.self, id: StackProjectGroup.storageId(for: id))
    }

    private nonisolated func didChange() {
        let center = notificationCenter
        Task { @MainActor in
            center.post(name: .stackProjectsDidChange, object: nil)
        }
    }

    /// The trimmed name, cut to `StackProject.maxNameLength` (the fields
    /// already stop there: this guards every other caller).
    static func validated(_ name: String) throws -> String {
        let trimmed = StackProject.cappedName(name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StackProjectStoreError.emptyName }
        return trimmed
    }

    /// `items` without repeats, first occurrence kept.
    static func deduped(_ items: [StackProjectItem]) -> [StackProjectItem] {
        var seen = Set<StackProjectItem>()
        return items.filter { seen.insert($0).inserted }
    }

    private static func listOrder(_ lhs: StackProject, _ rhs: StackProject) -> Bool {
        if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
        return lhs.createdAt < rhs.createdAt
    }
}

private extension StackProject {
    /// The file of the project's photo icon, if it has one.
    var photoFileName: String? {
        if case .photo(let fileName) = icon { return fileName }
        return nil
    }
}
