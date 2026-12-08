import Foundation

/// The kind of account the user sees and picks first. Decides the screens.
///
/// Derived from `ProviderType.category`, so nothing new is stored on
/// `AccountModel`. See `docs/plans/unified-account-categories.md`.
enum AccountCategory: String, Codable, CaseIterable, Hashable, Sendable {
    /// App Store Connect, Google Play.
    case stores
    /// Firebase (Amplitude later).
    case growth
    /// Code hosts: GitHub, GitLab, Azure DevOps (read-only).
    case code

    /// The accounts lists' section of a category that groups its services
    /// in one section (Code), `nil` for one section per service.
    var groupTitle: String? {
        switch self {
        case .stores, .growth: return nil
        case .code: return String(localized: "Code", comment: "Accounts lists and account wizard: the section of the code host accounts (GitHub, GitLab, Azure DevOps).")
        }
    }

    var groupIconName: String {
        switch self {
        case .stores: return "bag.fill"
        case .growth: return "chart.line.uptrend.xyaxis"
        case .code:   return "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// One screen or section of the Code category.
enum CodeCapability: String, CaseIterable, Hashable, Sendable {
    case repositories
    /// GitHub Actions, GitLab pipelines, Azure DevOps builds.
    case pipelines
    case pullRequests
    case tags
    case commits
}

/// One screen or section of the Stores category: one shared model, one
/// shared protocol. Each store declares which ones it supports.
enum StoreCapability: String, CaseIterable, Hashable, Sendable {
    case apps
    case releases
    case builds
    case testers
    case listings
    case reviews
    case team
    /// App Store Connect only: certificates, identifiers, profiles, devices.
    case signing
    case analytics
}

/// One screen or section of the Growth category.
enum GrowthCapability: String, CaseIterable, Hashable, Sendable {
    case projects
    case flags
    case audiences
    case metrics
    /// Firebase only (Cloud Messaging).
    case messaging
}

/// What a service supports inside its category. The case always matches the
/// descriptor's `category`.
enum ServiceCapabilities: Hashable, Sendable {
    case stores(Set<StoreCapability>)
    case growth(Set<GrowthCapability>)
    case code(Set<CodeCapability>)

    var category: AccountCategory {
        switch self {
        case .stores: return .stores
        case .growth: return .growth
        case .code:   return .code
        }
    }

    func supports(_ capability: StoreCapability) -> Bool {
        guard case .stores(let set) = self else { return false }
        return set.contains(capability)
    }

    func supports(_ capability: GrowthCapability) -> Bool {
        guard case .growth(let set) = self else { return false }
        return set.contains(capability)
    }

    func supports(_ capability: CodeCapability) -> Bool {
        guard case .code(let set) = self else { return false }
        return set.contains(capability)
    }
}
