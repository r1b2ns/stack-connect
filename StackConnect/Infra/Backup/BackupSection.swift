import Foundation

/// The parts of a full backup (plan `full-backup.md` §3.1), in display order.
/// Raw values are the keys of `BackupPayload.sections` in the file: never
/// rename one once shipped (only add). Also the coding keys of
/// `BackupSections`.
enum BackupSection: String, Codable, CodingKey, CaseIterable, Hashable, Sendable, Identifiable {
    /// Accounts of every provider, with their credentials (personal logins
    /// excepted, plan D3).
    case accounts
    /// Projects, their groups and the icon picked for each project.
    case projects
    /// The Now board and the Home widgets.
    case home
    /// Favorites, archived flags, orders and report preferences.
    case annotations
    /// Push alert categories and the watched repositories (no relay data).
    case push
    /// The repositories' favorite and archived flags (`code.repository`).
    case codeRepositories
    /// Authenticator (OTP) accounts, secrets included. Opt-in (plan D2).
    case authenticator
    /// App settings (security, privacy, Authenticator, reply templates…).
    case preferences

    var id: String { rawValue }

    /// What the export screen checks by default: everything but the
    /// Authenticator, whose secrets are device-only by design (plan D2).
    static let defaultExportSelection: Set<BackupSection> = Set(allCases).subtracting([.authenticator])
}
