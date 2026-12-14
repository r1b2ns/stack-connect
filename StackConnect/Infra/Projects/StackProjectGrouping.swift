import Foundation

/// The items of one store (or of Code) in a project, one section of the
/// project screen, as the accounts lists group accounts.
struct StackProjectItemGroup: Identifiable, Hashable {
    let kind: AccountProviderGroup.Kind
    let items: [StackProjectResolvedItem]

    /// The collapse key: the store's raw value or "code", like the accounts lists.
    var id: String { kind.id }
}

/// The single grouping rule of a project's items: App Store Connect, Google
/// Play, Firebase, then one "Code" section for GitHub, GitLab and Azure
/// DevOps (by host, then name); inside a store, by name then account.
enum StackProjectGrouping {

    static func groups(of items: [StackProjectResolvedItem]) -> [StackProjectItemGroup] {
        let grouped = Dictionary(grouping: items) { AccountProviderGroup.Kind(provider: $0.provider) }
        return grouped
            .sorted { $0.key.displayOrder < $1.key.displayOrder }
            .map { kind, items in
                StackProjectItemGroup(kind: kind, items: items.sorted(by: itemOrder))
            }
    }

    private static func itemOrder(_ lhs: StackProjectResolvedItem, _ rhs: StackProjectResolvedItem) -> Bool {
        let left = AccountWizardConfig.displayOrder(lhs.provider)
        let right = AccountWizardConfig.displayOrder(rhs.provider)
        if left != right { return left < right }
        switch lhs.title.localizedStandardCompare(rhs.title) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return lhs.account.name.localizedStandardCompare(rhs.account.name) == .orderedAscending
        }
    }

    /// The item count of each section, in section order, for the projects
    /// list's subtitle.
    static func counts(of items: [StackProjectResolvedItem]) -> [(kind: AccountProviderGroup.Kind, count: Int)] {
        groups(of: items).map { ($0.kind, $0.items.count) }
    }
}
