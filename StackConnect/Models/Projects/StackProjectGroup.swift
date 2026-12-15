import Foundation

/// A user-made section of the projects list (flag `projects`), e.g. "Clients"
/// or "Side projects". A project points at its group through
/// `StackProject.groupId`; a group holds no project data itself. Local only,
/// stored through `PersistentStorable` under `stackprojectgroup.<uuid>`
/// (`StackProjectStore`).
struct StackProjectGroup: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    /// Capped like a project name (`StackProject.maxNameLength`).
    var name: String
    let createdAt: Date
    /// Position among the groups (lowest first).
    var sortIndex: Int

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), sortIndex: Int = 0) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.sortIndex = sortIndex
    }

    var storageId: String { Self.storageId(for: id) }

    static func storageId(for id: UUID) -> String {
        "stackprojectgroup.\(id.uuidString)"
    }
}
