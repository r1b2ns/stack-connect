import Foundation

extension Notification.Name {
    /// Posted by `ProjectStore` after every write, so open project screens reload.
    static let projectsDidChange = Notification.Name("projectsDidChange")
}

/// What `ProjectStoring.importProjects(_:)` changed.
struct ProjectImportResult: Equatable, Sendable {
    /// Projects saved as new (their id wasn't stored).
    var created = 0
    /// Links added to projects already stored.
    var linksAdded = 0

    var changedAnything: Bool { created > 0 || linksAdded > 0 }
}

enum ProjectStoreError: Error, Equatable {
    /// The name is empty once trimmed.
    case emptyName
    /// No project is stored under that id (deleted meanwhile).
    case notFound
}

// MARK: - Protocol

/// The user's projects (plan `projects.md` §4): CRUD, ordering and links.
/// Projects are Codable documents in `PersistentStorable`, local only.
protocol ProjectStoring: Sendable {
    /// Every project, by `sortIndex` then creation date.
    func projects() async throws -> [ProjectModel]
    func project(id: UUID) async throws -> ProjectModel?
    /// Creates a project at the end of the list with `dashboard` as its
    /// widgets. `items` are deduped.
    @discardableResult
    func create(name: String, color: ProjectColor, items: [LinkedItemRef], dashboard: [HomeWidgetConfiguration]) async throws -> ProjectModel
    func rename(id: UUID, to name: String) async throws
    func setColor(id: UUID, to color: ProjectColor) async throws
    func delete(id: UUID) async throws
    /// Saves the list order: `ids` first, in that order; projects missing
    /// from `ids` keep their relative order after them.
    func reorder(ids: [UUID]) async throws
    /// Links `items` to the project, skipping those already linked (and
    /// duplicates inside `items`). Returns the links added.
    @discardableResult
    func addLinks(_ items: [LinkedItemRef], to projectId: UUID) async throws -> [ProjectLink]
    func removeLink(id linkId: UUID, from projectId: UUID) async throws
    /// Saves the project's dashboard (its widgets, in order).
    func setDashboard(_ dashboard: [HomeWidgetConfiguration], for projectId: UUID) async throws
    /// Removes every link to an item of `accountId` from every project
    /// (account deletion cascade). Returns how many links were removed.
    @discardableResult
    func removeLinks(ofAccount accountId: String) async throws -> Int
    /// Merges projects read from an account file (`AccountProjectsTransfer`),
    /// by project id: an unknown id is saved as is at the end of the list;
    /// a stored project only gains the links it lacks (its name, color, icon
    /// and dashboard stay the user's). Projects without a name are skipped.
    @discardableResult
    func importProjects(_ projects: [ProjectModel]) async throws -> ProjectImportResult
}

extension ProjectStoring {
    /// A project with an empty dashboard.
    @discardableResult
    func create(name: String, color: ProjectColor, items: [LinkedItemRef]) async throws -> ProjectModel {
        try await create(name: name, color: color, items: items, dashboard: [])
    }
}

// MARK: - Implementation

/// `ProjectStoring` over `PersistentStorable`. One store for the whole app
/// (`shared`): every screen, the account importer and the account deletion
/// cascade write through it, and its writes run one at a time
/// (`serialized`), so the read-modify-write of one can't interleave with
/// another's (an account deletion's `removeLinks(ofAccount:)` racing a
/// screen's `setDashboard` would otherwise save the deleted links back).
/// An actor alone isn't enough: it is reentrant at every storage `await`.
actor ProjectStore: ProjectStoring {

    private let storage: PersistentStorable
    private let notificationCenter: NotificationCenter
    /// The last write queued: the next one waits for it.
    private var lastWrite: Task<Void, Never>?

    init(storage: PersistentStorable, notificationCenter: NotificationCenter = .default) {
        self.storage = storage
        self.notificationCenter = notificationCenter
    }

    // MARK: Shared store

    @MainActor private static var sharedStore: ProjectStore?
    @MainActor private static var sharedStorageId: ObjectIdentifier?

    /// The one store over the app's storage (`SwiftDataStorable.shared`).
    @MainActor
    static var shared: ProjectStore {
        let storage: SwiftDataStorable = SwiftDataStorable.shared
        let storageId = ObjectIdentifier(storage)
        if let store = sharedStore, sharedStorageId == storageId { return store }
        let store = ProjectStore(storage: storage)
        sharedStore = store
        sharedStorageId = storageId
        return store
    }

    /// The shared store (kept for the screens' default arguments).
    @MainActor
    static func live() -> ProjectStore {
        shared
    }

    /// `shared` when `storage` is the app's storage and `notificationCenter`
    /// the default one; a store of its own otherwise (tests inject theirs).
    @MainActor
    static func store(for storage: PersistentStorable, notificationCenter: NotificationCenter = .default) -> ProjectStore {
        if notificationCenter === NotificationCenter.default,
           let appStorage = SwiftDataStorable.shared,
           (storage as AnyObject) === appStorage {
            return shared
        }
        return ProjectStore(storage: storage, notificationCenter: notificationCenter)
    }

    // MARK: ProjectStoring

    func projects() async throws -> [ProjectModel] {
        try await serialized { try await $0.unserializedProjects() }
    }

    func project(id: UUID) async throws -> ProjectModel? {
        try await serialized { try await $0.unserializedProject(id: id) }
    }

    @discardableResult
    func create(name: String, color: ProjectColor, items: [LinkedItemRef], dashboard: [HomeWidgetConfiguration]) async throws -> ProjectModel {
        let trimmed = try Self.validated(name)
        return try await serialized { store in
            let existing = try await store.unserializedProjects()
            let project = ProjectModel(
                name: trimmed,
                colorKey: color,
                links: Self.deduped(items).map { ProjectLink(item: $0) },
                dashboard: dashboard,
                sortIndex: (existing.map(\.sortIndex).max() ?? -1) + 1
            )
            try await store.storage.save(project, id: project.storageId)
            Log.print.info("[Projects] Created project with \(project.links.count) links")
            await store.didChange()
            return project
        }
    }

    func rename(id: UUID, to name: String) async throws {
        let trimmed = try Self.validated(name)
        try await update(id) { $0.name = trimmed }
    }

    func setColor(id: UUID, to color: ProjectColor) async throws {
        try await update(id) { $0.colorKey = color }
    }

    func delete(id: UUID) async throws {
        try await serialized { store in
            try await store.storage.delete(ProjectModel.self, id: ProjectModel.storageId(for: id))
            Log.print.info("[Projects] Deleted project")
            await store.didChange()
        }
    }

    func reorder(ids: [UUID]) async throws {
        try await serialized { store in
            let current = try await store.unserializedProjects()
            let position = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let ordered = current.enumerated().sorted { lhs, rhs in
                switch (position[lhs.element.id], position[rhs.element.id]) {
                case let (l?, r?): return l < r
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil):   return lhs.offset < rhs.offset
                }
            }.map(\.element)
            for (index, var project) in ordered.enumerated() where project.sortIndex != index {
                project.sortIndex = index
                try await store.storage.save(project, id: project.storageId)
            }
            await store.didChange()
        }
    }

    @discardableResult
    func addLinks(_ items: [LinkedItemRef], to projectId: UUID) async throws -> [ProjectLink] {
        try await serialized { store in
            var added: [ProjectLink] = []
            try await store.unserializedUpdate(projectId) { project in
                for item in Self.deduped(items) where !project.contains(item) {
                    let link = ProjectLink(item: item)
                    project.links.append(link)
                    added.append(link)
                }
            }
            return added
        }
    }

    func removeLink(id linkId: UUID, from projectId: UUID) async throws {
        try await update(projectId) { project in
            project.links.removeAll { $0.id == linkId }
            // The icon can't point at a link that is gone.
            if case .linkedApp(linkId) = project.icon {
                project.icon = .initials
            }
        }
    }

    func setDashboard(_ dashboard: [HomeWidgetConfiguration], for projectId: UUID) async throws {
        try await update(projectId) { $0.dashboard = dashboard }
        Log.print.info("[Projects] Saved a dashboard of \(dashboard.count) widgets")
    }

    /// Unknown links (`LinkedItemRef.unknown`, written by a newer version)
    /// of the account go too: their raw `accountId` names it.
    @discardableResult
    func removeLinks(ofAccount accountId: String) async throws -> Int {
        try await serialized { store in
            var removed = 0
            for var project in try await store.storage.fetchAll(ProjectModel.self) {
                let gone = Set(project.links.filter { $0.item.rawOrKnownAccountId == accountId }.map(\.id))
                guard !gone.isEmpty else { continue }
                project.links.removeAll { gone.contains($0.id) }
                if case .linkedApp(let linkId) = project.icon, gone.contains(linkId) {
                    project.icon = .initials
                }
                try await store.storage.save(project, id: project.storageId)
                removed += gone.count
            }
            if removed > 0 {
                Log.print.info("[Projects] Removed \(removed) links of a deleted account")
                await store.didChange()
            }
            return removed
        }
    }

    @discardableResult
    func importProjects(_ incoming: [ProjectModel]) async throws -> ProjectImportResult {
        try await serialized { store in
            var result = ProjectImportResult()
            var nextIndex = (try await store.unserializedProjects().map(\.sortIndex).max() ?? -1) + 1
            for imported in incoming {
                if var existing = try await store.unserializedProject(id: imported.id) {
                    let added = Self.deduped(imported.links.map(\.item))
                        .filter { !existing.contains($0) }
                        .map { item in imported.links.first { $0.item == item } ?? ProjectLink(item: item) }
                        .map { link in existing.links.contains { $0.id == link.id } ? ProjectLink(item: link.item, nickname: link.nickname) : link }
                    guard !added.isEmpty else { continue }
                    existing.links.append(contentsOf: added)
                    try await store.storage.save(existing, id: existing.storageId)
                    result.linksAdded += added.count
                } else {
                    guard let name = try? Self.validated(imported.name) else { continue }
                    var created = imported
                    created.name = name
                    var seen = Set<LinkedItemRef>()
                    created.links = imported.links.filter { seen.insert($0.item).inserted }
                    created.sortIndex = nextIndex
                    nextIndex += 1
                    try await store.storage.save(created, id: created.storageId)
                    result.created += 1
                }
            }
            if result.changedAnything {
                Log.print.info("[Projects] Imported \(result.created) projects and \(result.linksAdded) links into existing ones")
                await store.didChange()
            }
            return result
        }
    }

    // MARK: - Serialization

    /// Runs `operation` after every operation queued before it has finished.
    /// The queue position is taken synchronously on the actor, so calls run
    /// in the order they reached the store. `operation` must only use the
    /// `unserialized…` helpers (a nested `serialized` call would wait on
    /// itself).
    private func serialized<Value: Sendable>(_ operation: @escaping @Sendable (ProjectStore) async throws -> Value) async throws -> Value {
        let previous = lastWrite
        let task = Task<Value, Error> {
            await previous?.value
            return try await operation(self)
        }
        lastWrite = Task { _ = try? await task.value }
        return try await task.value
    }

    private func unserializedProjects() async throws -> [ProjectModel] {
        try await storage.fetchAll(ProjectModel.self).sorted(by: Self.listOrder)
    }

    private func unserializedProject(id: UUID) async throws -> ProjectModel? {
        try await storage.fetch(ProjectModel.self, id: ProjectModel.storageId(for: id))
    }

    private func unserializedUpdate(_ id: UUID, _ change: (inout ProjectModel) -> Void) async throws {
        guard var project = try await unserializedProject(id: id) else { throw ProjectStoreError.notFound }
        change(&project)
        try await storage.save(project, id: project.storageId)
        didChange()
    }

    // MARK: - Helpers

    private func update(_ id: UUID, _ change: @escaping @Sendable (inout ProjectModel) -> Void) async throws {
        try await serialized { store in
            try await store.unserializedUpdate(id, change)
        }
    }

    private func didChange() {
        let center = notificationCenter
        Task { @MainActor in
            center.post(name: .projectsDidChange, object: nil)
        }
    }

    private static func validated(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProjectStoreError.emptyName }
        return trimmed
    }

    /// `items` without repeats, first occurrence kept.
    static func deduped(_ items: [LinkedItemRef]) -> [LinkedItemRef] {
        var seen = Set<LinkedItemRef>()
        return items.filter { seen.insert($0).inserted }
    }

    private static func listOrder(_ lhs: ProjectModel, _ rhs: ProjectModel) -> Bool {
        if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
        return lhs.createdAt < rhs.createdAt
    }
}
