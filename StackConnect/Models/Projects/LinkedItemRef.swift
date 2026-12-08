import Foundation

/// The code host of a `LinkedItemRef.repository` link. Raw values are
/// persisted and must never change. No host is connected yet: repositories
/// arrive in a later phase (plan `projects.md` §9, phase 5).
enum CodeHostKind: String, Codable, CaseIterable, Hashable, Sendable {
    case github
    case gitlab
    case azureDevOps
}

/// A reference to an item inside one of the user's accounts (plan
/// `projects.md` §4). A project stores references only: no credentials, no
/// copied data.
///
/// Stored as a flat JSON object with a `type` discriminator, e.g.
/// `{"type":"appStoreApp","accountId":"…","appId":"…"}`. Decoding tolerates
/// anything it doesn't know (a case written by a newer version, or a known
/// case with a field it can't read): it becomes `.unknown`, which keeps the
/// original JSON and writes it back unchanged, so a newer version's links
/// survive a round trip through an older one.
enum LinkedItemRef: Hashable, Sendable {
    case appStoreApp(accountId: String, appId: String)
    case googlePlayApp(accountId: String, packageName: String)
    case firebaseProject(accountId: String, projectId: String)
    case firebaseApp(accountId: String, projectId: String, appId: String)
    /// A source repository. `path` is the full path as the host names it:
    /// "owner/name" on GitHub, "group/subgroup/name" on GitLab,
    /// "organization/project/repository" on Azure DevOps. Reserved: no host
    /// is supported yet, so these links resolve as unavailable.
    case repository(accountId: String, host: CodeHostKind, path: String)
    /// A link this version can't read. Kept as its raw JSON, never shown.
    case unknown(raw: Data)

    /// The account the item lives in; `nil` for `.unknown`.
    var accountId: String? {
        switch self {
        case .appStoreApp(let accountId, _),
             .googlePlayApp(let accountId, _),
             .firebaseProject(let accountId, _),
             .firebaseApp(let accountId, _, _),
             .repository(let accountId, _, _):
            return accountId
        case .unknown:
            return nil
        }
    }

    /// The service the item belongs to; `nil` for `.unknown`.
    var service: ProjectLinkService? {
        switch self {
        case .appStoreApp:                   return .appStore
        case .googlePlayApp:                 return .googlePlay
        case .firebaseProject, .firebaseApp: return .firebase
        case .repository(_, let host, _):    return .repository(host)
        case .unknown:                       return nil
        }
    }

    /// The item's own id in its service (app id, package name, project id,
    /// repository path), shown when nothing better is known.
    var itemIdentifier: String? {
        switch self {
        case .appStoreApp(_, let appId):           return appId
        case .googlePlayApp(_, let packageName):   return packageName
        case .firebaseProject(_, let projectId):   return projectId
        case .firebaseApp(_, _, let appId):        return appId
        case .repository(_, _, let path):          return path
        case .unknown:                             return nil
        }
    }
}

// MARK: - Codable

extension LinkedItemRef: Codable {

    private enum Kind: String {
        case appStoreApp, googlePlayApp, firebaseProject, firebaseApp, repository
    }

    private enum CodingKeys: String, CodingKey {
        case type, accountId, appId, packageName, projectId, host, path
    }

    init(from decoder: Decoder) throws {
        // Anything unreadable as a known case is kept as raw JSON.
        do {
            self = try Self.decodeKnown(from: decoder)
        } catch {
            let value = try ProjectJSONValue(from: decoder)
            self = .unknown(raw: try value.encoded())
        }
    }

    private static func decodeKnown(from decoder: Decoder) throws -> LinkedItemRef {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        guard let kind = Kind(rawValue: rawType) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown link type \(rawType)")
        }
        let accountId = try container.decode(String.self, forKey: .accountId)
        switch kind {
        case .appStoreApp:
            return .appStoreApp(accountId: accountId, appId: try container.decode(String.self, forKey: .appId))
        case .googlePlayApp:
            return .googlePlayApp(accountId: accountId, packageName: try container.decode(String.self, forKey: .packageName))
        case .firebaseProject:
            return .firebaseProject(accountId: accountId, projectId: try container.decode(String.self, forKey: .projectId))
        case .firebaseApp:
            return .firebaseApp(
                accountId: accountId,
                projectId: try container.decode(String.self, forKey: .projectId),
                appId: try container.decode(String.self, forKey: .appId)
            )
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
            try ProjectJSONValue.decoded(from: raw).encode(to: encoder)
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
        case .firebaseApp(let accountId, let projectId, let appId):
            try container.encode(Kind.firebaseApp.rawValue, forKey: .type)
            try container.encode(accountId, forKey: .accountId)
            try container.encode(projectId, forKey: .projectId)
            try container.encode(appId, forKey: .appId)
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

/// Any JSON value, so `LinkedItemRef.unknown` can keep a link it can't read
/// and write it back as it was.
enum ProjectJSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ProjectJSONValue])
    case object([String: ProjectJSONValue])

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
        } else if let value = try? container.decode([ProjectJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: ProjectJSONValue].self))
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

    static func decoded(from data: Data) throws -> ProjectJSONValue {
        try JSONDecoder().decode(ProjectJSONValue.self, from: data)
    }
}
