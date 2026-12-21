import Foundation

// MARK: - Payload

/// The plaintext JSON inside a `.scbackup` file (plan `full-backup.md` §4.2),
/// encrypted as a whole by `AccountCrypto` (the `.scexport` container,
/// unchanged).
///
/// Format rules:
/// - `kind` tells a backup from a per-account `.scexport`, whose payload has
///   no `kind`.
/// - `schemaVersion` greater than `currentSchemaVersion` is a file of a newer
///   app: `decode(from:)` throws `BackupPayloadError.newerSchemaVersion`.
/// - A section missing from `sections` was not exported. An unknown section
///   (written by a newer app with the same schema version) is ignored.
/// - Every section has its own DTOs (`Backup*DTO`), never the stored models,
///   so a model change does not break old files.
///
/// Security: a decoded payload holds every credential of the exported
/// accounts. Never log it, never put it in analytics.
struct BackupPayload: Codable, Equatable, Sendable {

    /// The `kind` of every backup payload.
    static let kindValue = "stackconnect.backup"
    /// The schema this version writes and reads.
    static let currentSchemaVersion = 1

    let kind: String
    let schemaVersion: Int
    let createdAt: Date
    /// `CFBundleShortVersionString` of the app that wrote the file.
    let appVersion: String
    /// Whether the user set a password (an unprotected file is encrypted with
    /// an empty password, plan D1). Informative: the reader still tries the
    /// empty password first.
    let passwordProtected: Bool
    var sections: BackupSections
    /// The `OnboardingProfile` raw value of the old device ("What do you
    /// do?"). Outside the sections: it always travels when it was set,
    /// whatever the selection, so the new device starts like the old one.
    var profile: String?

    init(
        createdAt: Date,
        appVersion: String,
        passwordProtected: Bool,
        sections: BackupSections,
        profile: String? = nil,
        schemaVersion: Int = BackupPayload.currentSchemaVersion
    ) {
        self.kind = Self.kindValue
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.passwordProtected = passwordProtected
        self.sections = sections
        self.profile = profile
    }

    /// The profile of the file: the top-level field, else the one earlier
    /// files kept in `preferences.onboardingProfile`. A raw value this
    /// version doesn't know is ignored.
    var onboardingProfile: OnboardingProfile? {
        (profile ?? sections.preferences?.onboardingProfile).flatMap(OnboardingProfile.init(rawValue:))
    }

    /// The sections present in the file, in display order.
    var includedSections: [BackupSection] {
        BackupSection.allCases.filter(sections.contains)
    }
}

// MARK: - Sections

/// The sections of a backup; `nil` means "not exported". Decoding ignores
/// keys it doesn't know, and drops the list entries it can't read (an
/// account of a provider this version doesn't know, for example) instead of
/// failing the whole file.
struct BackupSections: Codable, Equatable, Sendable {
    var accounts: [BackupAccountDTO]?
    var projects: BackupProjectsDTO?
    var home: BackupHomeDTO?
    var annotations: BackupAnnotationsDTO?
    var push: BackupPushDTO?
    var codeRepositories: [BackupCodeRepositoryDTO]?
    var authenticator: [BackupAuthenticatorAccountDTO]?
    var preferences: BackupPreferencesDTO?

    init(
        accounts: [BackupAccountDTO]? = nil,
        projects: BackupProjectsDTO? = nil,
        home: BackupHomeDTO? = nil,
        annotations: BackupAnnotationsDTO? = nil,
        push: BackupPushDTO? = nil,
        codeRepositories: [BackupCodeRepositoryDTO]? = nil,
        authenticator: [BackupAuthenticatorAccountDTO]? = nil,
        preferences: BackupPreferencesDTO? = nil
    ) {
        self.accounts = accounts
        self.projects = projects
        self.home = home
        self.annotations = annotations
        self.push = push
        self.codeRepositories = codeRepositories
        self.authenticator = authenticator
        self.preferences = preferences
    }

    func contains(_ section: BackupSection) -> Bool {
        switch section {
        case .accounts:         return accounts != nil
        case .projects:         return projects != nil
        case .home:             return home != nil
        case .annotations:      return annotations != nil
        case .push:             return push != nil
        case .codeRepositories: return codeRepositories != nil
        case .authenticator:    return authenticator != nil
        case .preferences:      return preferences != nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: BackupSection.self)
        accounts = try container.decodeIfPresent(BackupLossyList<BackupAccountDTO>.self, forKey: .accounts)?.elements
        projects = try container.decodeIfPresent(BackupProjectsDTO.self, forKey: .projects)
        home = try container.decodeIfPresent(BackupHomeDTO.self, forKey: .home)
        annotations = try container.decodeIfPresent(BackupAnnotationsDTO.self, forKey: .annotations)
        push = try container.decodeIfPresent(BackupPushDTO.self, forKey: .push)
        codeRepositories = try container.decodeIfPresent(BackupLossyList<BackupCodeRepositoryDTO>.self, forKey: .codeRepositories)?.elements
        authenticator = try container.decodeIfPresent(BackupLossyList<BackupAuthenticatorAccountDTO>.self, forKey: .authenticator)?.elements
        preferences = try container.decodeIfPresent(BackupPreferencesDTO.self, forKey: .preferences)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: BackupSection.self)
        try container.encodeIfPresent(accounts, forKey: .accounts)
        try container.encodeIfPresent(projects, forKey: .projects)
        try container.encodeIfPresent(home, forKey: .home)
        try container.encodeIfPresent(annotations, forKey: .annotations)
        try container.encodeIfPresent(push, forKey: .push)
        try container.encodeIfPresent(codeRepositories, forKey: .codeRepositories)
        try container.encodeIfPresent(authenticator, forKey: .authenticator)
        try container.encodeIfPresent(preferences, forKey: .preferences)
    }
}

// MARK: - Errors

/// Why a decrypted payload can't be read as a backup.
enum BackupPayloadError: Error, Equatable {
    /// Valid JSON without the backup `kind`: a per-account `.scexport` when
    /// it has a `providerType`, else something else entirely.
    case notABackup(isAccountExport: Bool)
    /// Written by a newer app (`schemaVersion` greater than this one reads).
    case newerSchemaVersion(Int)
    /// Not JSON, or a backup missing required fields.
    case invalid
}

// MARK: - Coding

extension BackupPayload {

    /// The JSON of the payload: sorted keys (stable output), ISO 8601 dates
    /// with fractional seconds, `Data` as base64.
    func encoded() throws -> Data {
        try BackupCoding.makeEncoder().encode(self)
    }

    /// Reads a decrypted payload: checks `kind` and `schemaVersion` before
    /// decoding the sections, so a `.scexport` or a newer file is told apart
    /// from a damaged one.
    static func decode(from data: Data) throws -> BackupPayload {
        let header: Header
        do {
            header = try JSONDecoder().decode(Header.self, from: data)
        } catch {
            throw BackupPayloadError.invalid
        }
        guard header.kind == kindValue else {
            throw BackupPayloadError.notABackup(isAccountExport: header.providerType != nil)
        }
        guard let schemaVersion = header.schemaVersion else { throw BackupPayloadError.invalid }
        guard schemaVersion <= currentSchemaVersion else {
            throw BackupPayloadError.newerSchemaVersion(schemaVersion)
        }
        do {
            return try BackupCoding.makeDecoder().decode(BackupPayload.self, from: data)
        } catch {
            // The decoding error may quote values of the payload: never logged.
            Log.print.error("[Backup] A backup payload failed to decode")
            throw BackupPayloadError.invalid
        }
    }

    /// The fields read before anything else.
    private struct Header: Decodable {
        let kind: String?
        let schemaVersion: Int?
        /// Present in a per-account `.scexport` payload.
        let providerType: String?
    }
}

/// The JSON coders of a backup payload.
enum BackupCoding {

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dataEncodingStrategy = .base64
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(fractionalFormatter().string(from: date))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dataDecodingStrategy = .base64
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = fractionalFormatter().date(from: raw) ?? plainFormatter().date(from: raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date")
        }
        return decoder
    }

    // Formatters are built per call: `ISO8601DateFormatter` is not Sendable.
    private static func fractionalFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private static func plainFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }
}

// MARK: - Lossy list

/// A JSON array decoded element by element: an element that fails to decode
/// is dropped (and counted in the log), the others are kept.
struct BackupLossyList<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements: [Element] = []
        var dropped = 0
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                elements.append(element)
            } else {
                // Moves past the unreadable element.
                _ = try? container.decode(BackupSkippedElement.self)
                dropped += 1
            }
        }
        if dropped > 0 {
            Log.print.notice("[Backup] Dropped \(dropped) unreadable \(String(describing: Element.self), privacy: .public) entries")
        }
        self.elements = elements
    }
}

/// Decodes (and discards) any JSON value.
private struct BackupSkippedElement: Decodable {
    init(from decoder: Decoder) throws {}
}
