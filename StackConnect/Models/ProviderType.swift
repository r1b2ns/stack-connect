import SwiftUI

/// The concrete service of an account. Raw values are persisted and must never
/// change.
///
/// Every property forwards to `ServiceRegistry`, the single description of a
/// service.
enum ProviderType: String, Codable, CaseIterable, Hashable {
    case apple
    case firebase
    case googlePlay
    /// Code hosts (plan `projects.md` §9, phase 5), each behind its own flag
    /// for new accounts (`githubAccounts`, `gitlabAccounts`,
    /// `azureDevOpsAccounts`).
    case github
    case gitlab
    case azureDevOps

    /// The service's description in the registry.
    var descriptor: ServiceDescriptor {
        ServiceRegistry.descriptor(for: self)
    }

    /// The kind of account (Stores or Growth). Derived, never stored.
    var category: AccountCategory {
        descriptor.category
    }

    var displayName: String {
        descriptor.displayName
    }

    var iconName: String {
        descriptor.iconName
    }

    var color: Color {
        descriptor.color
    }

    /// The code host of a Code account, `nil` for the stores and Growth.
    var codeHost: CodeHostKind? {
        switch self {
        case .github:      return .github
        case .gitlab:      return .gitlab
        case .azureDevOps: return .azureDevOps
        case .apple, .firebase, .googlePlay: return nil
        }
    }

    // MARK: - Capabilities

    /// Whether accounts of this provider can be exported to an encrypted
    /// `.scexport` file. Drives every export entry point (see
    /// `AccountModel.isExportable`) and `AccountExporter`.
    var supportsExport: Bool {
        descriptor.supportsExport
    }

    /// Whether the provider's account list offers importing a `.scexport` file.
    /// Settings › Accounts keeps accepting any provider's file, so `.scexport`
    /// files already in circulation stay importable.
    var supportsImport: Bool {
        descriptor.supportsImport
    }

    /// Whether accounts carry an `AccountRole` (picker in Add Account and
    /// Account Settings, badge in the account lists). The role is an App Store
    /// Connect concept, so Google Play accounts always keep `.unspecified`.
    /// Firebase keeps the picker it always had.
    var supportsAccountRole: Bool {
        descriptor.supportsAccountRole
    }
}
