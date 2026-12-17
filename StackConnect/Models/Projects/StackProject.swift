import Foundation

/// A user-made group of items from any of their accounts (flag `projects`):
/// e.g. "Contoso" = the iOS app in App Store Connect, the Android app in
/// Google Play and the repository in Azure DevOps. Local only, stored through
/// `PersistentStorable` under `stackproject.<uuid>` (`StackProjectStore`).
///
/// The type is named `StackProject` (not `ProjectModel`) on purpose:
/// `LegacyProjectsCleanup` deletes stored rows of type `ProjectModel` once.
struct StackProject: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    /// The linked items, in the order they were linked. No duplicates.
    var items: [StackProjectItem]
    let createdAt: Date
    /// Position in the projects list (lowest first).
    var sortIndex: Int
    /// The items pinned to the top of this project's screen, in the order
    /// they were favorited. Always a subset of `items`: unlinking an item
    /// (or the account deletion cascade) also unfavorites it. Projects saved
    /// before favorites existed decode with none.
    var favoriteItems: [StackProjectItem]
    /// The color picked when the project was created (onboarding), `nil` for
    /// projects made before colors existed (they keep the default tint).
    var color: StackProjectColor?
    /// What the project is for, as the user wrote it: trimmed, `nil` when
    /// empty. Projects saved before descriptions existed decode with none.
    var description: String?
    /// The user-made group (section of the projects list) the project is in,
    /// `nil` when ungrouped. Projects saved before groups existed decode with
    /// none. A group id that no longer resolves reads as ungrouped.
    var groupId: UUID?
    /// The icon picked in the editor (`StackProjectIcon`), `nil` for the
    /// default look. Projects saved before icons existed decode with none;
    /// an icon this version can't read is none too.
    var icon: StackProjectIcon?

    init(
        id: UUID = UUID(),
        name: String,
        items: [StackProjectItem] = [],
        createdAt: Date = Date(),
        sortIndex: Int = 0,
        favoriteItems: [StackProjectItem] = [],
        color: StackProjectColor? = nil,
        description: String? = nil,
        groupId: UUID? = nil,
        icon: StackProjectIcon? = nil
    ) {
        self.id = id
        self.name = name
        self.items = items
        self.createdAt = createdAt
        self.sortIndex = sortIndex
        self.favoriteItems = favoriteItems
        self.color = color
        self.description = description
        self.groupId = groupId
        self.icon = icon
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, items, createdAt, sortIndex, favoriteItems, color, description, groupId, icon
    }

    /// Custom only so `favoriteItems`, `color` and `description` are optional
    /// in stored JSON (written by an older version); encoding stays synthesized.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        items = try container.decode([StackProjectItem].self, forKey: .items)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        sortIndex = try container.decode(Int.self, forKey: .sortIndex)
        favoriteItems = try container.decodeIfPresent([StackProjectItem].self, forKey: .favoriteItems) ?? []
        // A palette key this version doesn't know (or none) is no color.
        color = (try? container.decodeIfPresent(String.self, forKey: .color)).flatMap { $0 }.flatMap(StackProjectColor.init(rawValue:))
        description = try container.decodeIfPresent(String.self, forKey: .description)
        groupId = try container.decodeIfPresent(UUID.self, forKey: .groupId)
        // No key (an older version) or an icon this version can't read: the
        // default look, never a failed project.
        icon = (try? container.decodeIfPresent(StackProjectIcon.self, forKey: .icon)).flatMap { $0 }
    }

    /// The longest project name, in user-perceived characters after
    /// trimming. Names stored before the cap keep loading; it applies once
    /// a name is edited.
    static let maxNameLength = 40

    /// `name` as a name field keeps it: unchanged when it fits (spaces
    /// included, so typing isn't disturbed), else trimmed and cut to
    /// `maxNameLength` characters (typing past it, a paste, a long suggestion).
    static func cappedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxNameLength else { return name }
        return String(trimmed.prefix(maxNameLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The counter under a name field: the trimmed length.
    static func nameLength(_ name: String) -> Int {
        name.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    /// A description as stored: trimmed, `nil` when nothing is left.
    static func normalizedDescription(_ description: String?) -> String? {
        guard let trimmed = description?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    var storageId: String { Self.storageId(for: id) }

    static func storageId(for id: UUID) -> String {
        "stackproject.\(id.uuidString)"
    }

    /// The items this version can show (unknown kinds are kept but never shown).
    var knownItems: [StackProjectItem] {
        items.filter { !$0.isUnknown }
    }

    func isFavorite(_ item: StackProjectItem) -> Bool {
        favoriteItems.contains(item)
    }

    /// Drops favorites that are no longer linked (keeps the invariant
    /// `favoriteItems ⊆ items` after any change to `items`).
    mutating func pruneFavorites() {
        let linked = Set(items)
        favoriteItems.removeAll { !linked.contains($0) }
    }
}

// MARK: - Color

/// A project's color: a palette key, never a raw value (plan `projects.md`
/// §3). Raw values are persisted and must never change.
enum StackProjectColor: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case blue
    case green
    case orange
    case purple
    case pink
    case gray

    var id: String { rawValue }

    /// The palette color, `n` projects in: blue, green, orange, … then again.
    static func cycling(_ index: Int) -> StackProjectColor {
        allCases[((index % allCases.count) + allCases.count) % allCases.count]
    }
}

// MARK: - Item

/// A reference to one item inside one of the user's accounts. A project
/// stores references only: no credentials, no copied data.
///
/// Stored as a flat JSON object with a stable `type` discriminator, e.g.
/// `{"type":"appStoreApp","accountId":"…","appId":"…"}`. Decoding never fails
/// on a link it can't read (a kind written by a newer version, or a known kind
/// missing a field): it becomes `.unknown`, which keeps the original JSON and
/// writes it back unchanged, so a newer version's links survive a round trip
/// through an older one.
enum StackProjectItem: Hashable, Sendable {
    case appStoreApp(accountId: String, appId: String)
    case googlePlayApp(accountId: String, packageName: String)
    case firebaseProject(accountId: String, projectId: String)
    /// `path` is the full path as the host names it: "owner/name" (GitHub),
    /// "group/subgroup/name" (GitLab), "organization/project/repository"
    /// (Azure DevOps), i.e. `CodeRepository.fullPath`.
    case repository(accountId: String, host: CodeHostKind, path: String)
    /// A link this version can't read. Kept as its raw JSON, never shown.
    case unknown(raw: Data)

    /// The account the item lives in; for `.unknown`, its raw `accountId` when
    /// it has one (so an account deletion still removes it).
    var accountId: String? {
        switch self {
        case .appStoreApp(let accountId, _),
             .googlePlayApp(let accountId, _),
             .firebaseProject(let accountId, _),
             .repository(let accountId, _, _):
            return accountId
        case .unknown(let raw):
            guard case .object(let fields)? = try? StackProjectJSONValue.decoded(from: raw),
                  case .string(let accountId)? = fields["accountId"] else { return nil }
            return accountId
        }
    }

    /// The store or service of the item's account; `nil` for `.unknown`.
    var provider: ProviderType? {
        switch self {
        case .appStoreApp:                return .apple
        case .googlePlayApp:              return .googlePlay
        case .firebaseProject:            return .firebase
        case .repository(_, let host, _): return host.providerType
        case .unknown:                    return nil
        }
    }

    /// The item's own id in its service (app id, package name, project id,
    /// repository path), shown when nothing better is known.
    var identifier: String? {
        switch self {
        case .appStoreApp(_, let appId):         return appId
        case .googlePlayApp(_, let packageName): return packageName
        case .firebaseProject(_, let projectId): return projectId
        case .repository(_, _, let path):        return path
        case .unknown:                           return nil
        }
    }

    var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }
}

// MARK: - Codable

extension StackProjectItem: Codable {

    /// The persisted `type` values. Must never change.
    enum Kind: String {
        case appStoreApp, googlePlayApp, firebaseProject, repository
    }

    private enum CodingKeys: String, CodingKey {
        case type, accountId, appId, packageName, projectId, host, path
    }

    init(from decoder: Decoder) throws {
        do {
            self = try Self.decodeKnown(from: decoder)
        } catch {
            // Anything unreadable as a known kind is kept as raw JSON.
            let value = try StackProjectJSONValue(from: decoder)
            self = .unknown(raw: try value.encoded())
        }
    }

    private static func decodeKnown(from decoder: Decoder) throws -> StackProjectItem {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        guard let kind = Kind(rawValue: rawType) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown item type \(rawType)")
        }
        let accountId = try container.decode(String.self, forKey: .accountId)
        switch kind {
        case .appStoreApp:
            return .appStoreApp(accountId: accountId, appId: try container.decode(String.self, forKey: .appId))
        case .googlePlayApp:
            return .googlePlayApp(accountId: accountId, packageName: try container.decode(String.self, forKey: .packageName))
        case .firebaseProject:
            return .firebaseProject(accountId: accountId, projectId: try container.decode(String.self, forKey: .projectId))
        case .repository:
            return .repository(
                accountId: accountId,
                host: try container.decode(CodeHostKind.self, forKey: .host),
                path: try container.decode(String.self, forKey: .path)
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        if case .unknown(let raw) = self {
            try StackProjectJSONValue.decoded(from: raw).encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .appStoreApp(let accountId, let appId):
            try container.encode(Kind.appStoreApp.rawValue, forKey: .type)
            try container.encode(accountId, forKey: .accountId)
            try container.encode(appId, forKey: .appId)
        case .googlePlayApp(let accountId, let packageName):
            try container.encode(Kind.googlePlayApp.rawValue, forKey: .type)
            try container.encode(accountId, forKey: .accountId)
            try container.encode(packageName, forKey: .packageName)
        case .firebaseProject(let accountId, let projectId):
            try container.encode(Kind.firebaseProject.rawValue, forKey: .type)
            try container.encode(accountId, forKey: .accountId)
            try container.encode(projectId, forKey: .projectId)
        case .repository(let accountId, let host, let path):
            try container.encode(Kind.repository.rawValue, forKey: .type)
            try container.encode(accountId, forKey: .accountId)
            try container.encode(host, forKey: .host)
            try container.encode(path, forKey: .path)
        case .unknown:
            break
        }
    }
}

// MARK: - Raw JSON

/// Any JSON value, so `StackProjectItem.unknown` can keep a link it can't
/// read and write it back as it was.
enum StackProjectJSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([StackProjectJSONValue])
    case object([String: StackProjectJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([StackProjectJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: StackProjectJSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:                try container.encodeNil()
        case .bool(let value):     try container.encode(value)
        case .number(let value):   try container.encode(value)
        case .string(let value):   try container.encode(value)
        case .array(let value):    try container.encode(value)
        case .object(let value):   try container.encode(value)
        }
    }

    /// Stable bytes (sorted keys), so equal values compare equal as `Data`.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decoded(from data: Data) throws -> StackProjectJSONValue {
        try JSONDecoder().decode(StackProjectJSONValue.self, from: data)
    }
}
