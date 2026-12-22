import APIProviderFirebase
import Foundation

// MARK: - Version

/// What the version list says about one published version of the template.
struct RemoteConfigVersionInfo: Identifiable, Hashable, Sendable {

    enum Author: Hashable, Sendable {
        case person(name: String?, email: String?)
        case serviceAccount(email: String)
    }

    /// Where it was published from.
    enum Origin: Hashable, Sendable {
        case console
        case restAPI
        case adminSDK
        /// An origin added to the API later, as the API names it.
        case other(String)
    }

    let number: String
    let date: Date?
    /// `nil` when Google doesn't say (a legacy version).
    let author: Author?
    let origin: Origin?
    /// Published without checking for someone else's changes.
    let isForced: Bool
    let isRollback: Bool
    /// The version a rollback went back to.
    let rollbackSource: String?
    /// The version's description; `nil` when empty.
    let note: String?
    let isLegacy: Bool

    var id: String { number }

    /// The project's first version ever, not the oldest one kept.
    var isFirst: Bool { number == "1" }

    /// `true` when it was published before `other`.
    func isOlder(than other: RemoteConfigVersionInfo) -> Bool {
        guard let mine = Int64(number), let theirs = Int64(other.number) else {
            return (date ?? .distantPast) < (other.date ?? .distantPast)
        }
        return mine < theirs
    }

    init(number: String, date: Date? = nil, author: Author? = nil, origin: Origin? = nil, isForced: Bool = false,
         isRollback: Bool = false, rollbackSource: String? = nil, note: String? = nil, isLegacy: Bool = false) {
        self.number = number
        self.date = date
        self.author = author
        self.origin = origin
        self.isForced = isForced
        self.isRollback = isRollback
        self.rollbackSource = rollbackSource
        self.note = note
        self.isLegacy = isLegacy
    }

    /// `nil` without a version number: there is nothing to open.
    init?(_ version: RemoteConfigVersion) {
        func nonEmpty(_ text: String?) -> String? {
            text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        }
        guard let number = nonEmpty(version.versionNumber) else { return nil }
        // An absent int64 may also be sent as "0".
        let source = nonEmpty(version.rollbackSource).flatMap { $0 == "0" ? nil : $0 }
        self.init(
            number: number,
            date: version.updateTime.flatMap(ISO8601DateParser.date),
            author: Author(name: nonEmpty(version.updateUser?.name), email: nonEmpty(version.updateUser?.email)),
            origin: nonEmpty(version.updateOrigin).flatMap(Origin.init),
            isForced: version.updateType == "FORCED_UPDATE",
            isRollback: version.updateType == "ROLLBACK" || source != nil,
            rollbackSource: source,
            note: nonEmpty(version.description),
            isLegacy: version.isLegacy == true
        )
    }
}

extension RemoteConfigVersionInfo.Author {

    init?(name: String?, email: String?) {
        if let email, email.lowercased().hasSuffix("gserviceaccount.com") {
            self = .serviceAccount(email: email)
        } else if name != nil || email != nil {
            self = .person(name: name, email: email)
        } else {
            return nil
        }
    }
}

extension RemoteConfigVersionInfo.Origin {

    init?(_ raw: String) {
        switch raw {
        case "REMOTE_CONFIG_UPDATE_ORIGIN_UNSPECIFIED": return nil
        case "CONSOLE": self = .console
        case "REST_API": self = .restAPI
        case "ADMIN_SDK_NODE": self = .adminSDK
        default: self = .other(raw)
        }
    }
}

// MARK: - Snapshot

/// A published version with its content. Read-only: it never carries an ETag,
/// so it can't be published by mistake.
struct RemoteConfigSnapshot: Sendable {

    let info: RemoteConfigVersionInfo
    let template: RemoteConfigTemplate
    /// The template's own JSON without its version, with sorted keys and
    /// without the fields that only repeat a default (`rawJSON` of two
    /// versions differs only when their content does).
    let rawJSON: String

    /// Decodes the body of `GET …/remoteConfig?versionNumber=N`.
    init(info: RemoteConfigVersionInfo, data: Data) throws {
        self.info = info
        template = try JSONDecoder().decode(RemoteConfigTemplate.self, from: data)
        rawJSON = RemoteConfigRawTemplate.canonical(String(decoding: data, as: UTF8.self)) ?? ""
    }
}

// MARK: - Raw template

/// The template's JSON as text to compare, for what the typed models don't
/// know (a field added to the API later).
enum RemoteConfigRawTemplate {

    static func canonical(_ text: String) -> String? {
        guard let root = JSONTextFormatter.parse(text) else { return nil }
        let normalized = root
            .dropping { key, value in key == "version" || isETag(key) || value.isEmptyCollection }
            .mapping("conditions") { $0.mappingItems(normalizedCondition) }
            .mapping("parameters") { $0.mappingValues(normalizedParameter) }
            .mapping("parameterGroups") { $0.mappingValues(normalizedGroup) }
        return JSONTextFormatter.canonical(normalized)
    }

    private static func normalizedCondition(_ node: JSONTextNode) -> JSONTextNode {
        node.dropping { key, value in
            isETag(key) || key == "tagColor" && value == .scalar(#""CONDITION_DISPLAY_COLOR_UNSPECIFIED""#) || isEmptyDescription(key, value)
        }
    }

    private static func normalizedGroup(_ node: JSONTextNode) -> JSONTextNode {
        node.dropping { key, value in isETag(key) || isEmptyDescription(key, value) || (key == "parameters" && value.isEmptyCollection) }
            .mapping("parameters") { $0.mappingValues(normalizedParameter) }
    }

    private static func normalizedParameter(_ node: JSONTextNode) -> JSONTextNode {
        node.dropping { key, value in
            isETag(key)
                || isEmptyDescription(key, value)
                || (key == "conditionalValues" && value.isEmptyCollection)
                || (key == "valueType" && [.scalar(#""STRING""#), .scalar("\"\(FirebaseGrowthMapper.unspecifiedValueType)\"")].contains(value))
        }
    }

    /// Not content: it changes with every publish. Only asked for the fields of
    /// the template, a condition, a parameter or a group, never for the names
    /// of parameters or groups.
    private static func isETag(_ key: String) -> Bool { key == "etag" }

    private static func isEmptyDescription(_ key: String, _ value: JSONTextNode) -> Bool {
        key == "description" && value == .scalar(#""""#)
    }
}

private extension JSONTextNode {

    var isEmptyCollection: Bool {
        switch self {
        case .object(let members): return members.isEmpty
        case .array(let items): return items.isEmpty
        case .scalar: return false
        }
    }

    /// An object without the members `isDropped` picks (by key without quotes).
    func dropping(_ isDropped: (String, JSONTextNode) -> Bool) -> JSONTextNode {
        guard case .object(let members) = self else { return self }
        return .object(members.filter { !isDropped(String($0.key.dropFirst().dropLast()), $0.value) })
    }

    func mapping(_ key: String, _ transform: (JSONTextNode) -> JSONTextNode) -> JSONTextNode {
        guard case .object(let members) = self else { return self }
        return .object(members.map { $0.key == "\"\(key)\"" ? Member(key: $0.key, value: transform($0.value)) : $0 })
    }

    func mappingValues(_ transform: (JSONTextNode) -> JSONTextNode) -> JSONTextNode {
        guard case .object(let members) = self else { return self }
        return .object(members.map { Member(key: $0.key, value: transform($0.value)) })
    }

    func mappingItems(_ transform: (JSONTextNode) -> JSONTextNode) -> JSONTextNode {
        guard case .array(let items) = self else { return self }
        return .array(items.map(transform))
    }
}
