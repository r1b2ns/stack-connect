import Foundation

/// A code host (GitHub, GitLab, Azure DevOps). Raw values are persisted
/// (accounts, snapshots, push subscriptions) and must never change.
enum CodeHostKind: String, Codable, CaseIterable, Hashable, Sendable {
    case github
    case gitlab
    case azureDevOps
}
