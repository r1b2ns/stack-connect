import SwiftUI

// MARK: - Group

/// The accounts of one store, as one section of the unified accounts lists
/// (Home › Accounts and Settings › Accounts). The code hosts (GitHub, GitLab,
/// Azure DevOps) share one "Code" section instead.
struct AccountProviderGroup: Identifiable, Hashable {

    enum Kind: Hashable {
        /// One store's (or Growth service's) accounts.
        case provider(ProviderType)
        /// Every service of a category in one section (Code).
        case category(AccountCategory)
    }

    let kind: Kind
    /// In name order (by store, then name, in a category section).
    let accounts: [AccountModel]

    init(provider: ProviderType, accounts: [AccountModel]) {
        self.kind = .provider(provider)
        self.accounts = accounts
    }

    init(kind: Kind, accounts: [AccountModel]) {
        self.kind = kind
        self.accounts = accounts
    }

    /// The collapse key (`AccountGroupCollapseStoring`): the store's raw
    /// value, or the category's ("code").
    var id: String { kind.id }

    /// The store of a single-store section, `nil` for a category section.
    var provider: ProviderType? {
        if case .provider(let provider) = kind { return provider }
        return nil
    }

    /// The stores the section holds accounts of.
    var providers: [ProviderType] { kind.providers }

    var title: String { kind.title }

    var iconName: String { kind.iconName }

    var color: Color { kind.color }
}

// MARK: - Kind

/// The section of a store (or of a category such as Code), shared by the
/// accounts lists and a project's items (`StackProjectGrouping`).
extension AccountProviderGroup.Kind {

    /// The section of `provider`: its own, or its category's when the
    /// category groups its services in one section (the code hosts: Code).
    init(provider: ProviderType) {
        if provider.category.groupTitle != nil {
            self = .category(provider.category)
        } else {
            self = .provider(provider)
        }
    }

    /// The store's raw value, or the category's ("code").
    var id: String {
        switch self {
        case .provider(let provider): return provider.rawValue
        case .category(let category): return category.rawValue
        }
    }

    /// The stores the section holds, in the accounts lists' order.
    var providers: [ProviderType] {
        switch self {
        case .provider(let provider):
            return [provider]
        case .category(let category):
            return ProviderType.allCases
                .filter { $0.category == category }
                .sorted { AccountWizardConfig.displayOrder($0) < AccountWizardConfig.displayOrder($1) }
        }
    }

    var title: String {
        switch self {
        case .provider(let provider): return provider.displayName
        case .category(let category): return category.groupTitle ?? ""
        }
    }

    var iconName: String {
        switch self {
        case .provider(let provider): return provider.iconName
        case .category(let category): return category.groupIconName
        }
    }

    var color: Color {
        switch self {
        case .provider(let provider): return provider.color
        case .category: return .indigo
        }
    }

    /// The position of the section: App Store Connect, Google Play,
    /// Firebase, then Code.
    var displayOrder: Int {
        providers.map(AccountWizardConfig.displayOrder).min() ?? .max
    }
}

// MARK: - Listing

/// The single rule of the unified accounts lists: one group per store with
/// accounts, in the order App Store Connect, Google Play, Firebase, then one
/// "Code" group for GitHub, GitLab and Azure DevOps, and the search that
/// filters them (plan `unified-accounts.md` §2). Every stored account is
/// listed: feature flags only gate adding new accounts.
enum AccountsListing {

    /// Groups `accounts` by store (the code hosts together, by host then
    /// name), skipping groups without accounts.
    static func groups(of accounts: [AccountModel]) -> [AccountProviderGroup] {
        let ordered = ProviderType.allCases
            .sorted { AccountWizardConfig.displayOrder($0) < AccountWizardConfig.displayOrder($1) }
        var groups: [AccountProviderGroup] = []
        var categoryGroups: Set<AccountCategory> = []
        for provider in ordered {
            if provider.category.groupTitle != nil {
                let category = provider.category
                guard categoryGroups.insert(category).inserted else { continue }
                let matching = ordered
                    .filter { $0.category == category }
                    .flatMap { host in sortedByName(accounts.filter { $0.providerType == host }) }
                if !matching.isEmpty {
                    groups.append(AccountProviderGroup(kind: .category(category), accounts: matching))
                }
                continue
            }
            let matching = sortedByName(accounts.filter { $0.providerType == provider })
            if !matching.isEmpty {
                groups.append(AccountProviderGroup(provider: provider, accounts: matching))
            }
        }
        return groups
    }

    private static func sortedByName(_ accounts: [AccountModel]) -> [AccountModel] {
        accounts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `groups` narrowed to the accounts matching `query`; groups left empty
    /// are dropped. An empty (or blank) query keeps everything.
    static func filter(_ groups: [AccountProviderGroup], query: String) -> [AccountProviderGroup] {
        let needle = normalized(query)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            let matching = group.accounts.filter { matches($0, needle: needle) }
            return matching.isEmpty ? nil : AccountProviderGroup(kind: group.kind, accounts: matching)
        }
    }

    /// Whether `account` matches `query`: its name, its store or how it is
    /// connected ("API Key", "Apple ID", "Service Account Key", "Google Account").
    static func matches(_ account: AccountModel, query: String) -> Bool {
        let needle = normalized(query)
        return needle.isEmpty || matches(account, needle: needle)
    }

    private static func matches(_ account: AccountModel, needle: String) -> Bool {
        let haystack = [
            account.name,
            account.providerType.displayName,
            account.providerType.category.groupTitle ?? "",
            account.connection.title
        ]
        return haystack.contains { normalized($0).contains(needle) }
    }

    /// Case-, diacritic- and width-insensitive, trimmed.
    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

// MARK: - Summary

/// The "Summary" of the Accounts rows (Settings, Home): how many accounts,
/// how many need attention, and how many per store.
struct AccountsSummary: Equatable {

    struct ProviderCount: Equatable, Identifiable {
        let provider: ProviderType
        let count: Int
        var id: String { provider.rawValue }
    }

    let total: Int
    /// Accounts with any status (disconnected, reconnecting or action needed).
    let needsAttention: Int
    /// One entry per store with at least one account, in list order.
    let providers: [ProviderCount]

    static let empty = AccountsSummary(total: 0, needsAttention: 0, providers: [])

    init(total: Int, needsAttention: Int, providers: [ProviderCount]) {
        self.total = total
        self.needsAttention = needsAttention
        self.providers = providers
    }

    /// - Parameters:
    ///   - accounts: the stored accounts.
    ///   - statuses: their statuses, keyed by account id (accounts without one are absent).
    init(accounts: [AccountModel], statuses: [String: AccountStatus]) {
        let groups = AccountsListing.groups(of: accounts)
        let shown = groups.flatMap(\.accounts)
        self.total = shown.count
        self.needsAttention = shown.filter { statuses[$0.id] != nil }.count
        // One chip per store, the code hosts each with their own.
        self.providers = groups.flatMap { group in
            group.providers.compactMap { provider in
                let count = group.accounts.filter { $0.providerType == provider }.count
                return count > 0 ? ProviderCount(provider: provider, count: count) : nil
            }
        }
    }
}

// MARK: - List state

/// What both unified accounts lists show (Home › Accounts, Settings ›
/// Accounts): the groups, the search and the account statuses.
struct AccountsListingState {
    /// Every visible account, in list order (stores hidden by a flag are left out).
    var accounts: [AccountModel] = []
    /// One group per store with accounts, before the search.
    var groups: [AccountProviderGroup] = []
    /// `.searchable` text: matches the name, the store and the connection.
    var query = ""
    var isLoading = false
    var hasLoaded = false
    /// Problems of the listed accounts (`AccountStatusResolving`), keyed by
    /// account id; accounts without one are absent (connected).
    var accountStatuses: [String: AccountStatus] = [:]
    /// Store sections the person collapsed (`AccountProviderGroup.id`),
    /// restored from `AccountGroupCollapseStoring`. All start expanded.
    var collapsedGroupIds: Set<String> = []

    /// What the list renders: `groups` narrowed by `query`.
    var visibleGroups: [AccountProviderGroup] {
        AccountsListing.filter(groups, query: query)
    }

    var visibleCount: Int {
        visibleGroups.reduce(0) { $0 + $1.accounts.count }
    }

    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the section of `group` shows its accounts. A search opens
    /// every section, so results never hide inside a collapsed one.
    func isExpanded(_ group: AccountProviderGroup) -> Bool {
        isSearching || !collapsedGroupIds.contains(group.id)
    }

    /// Expands or collapses the section `groupId`. Ignored while searching
    /// (every section is forced open). Returns whether anything changed, so
    /// the caller saves only real changes.
    @discardableResult
    mutating func setGroup(_ groupId: String, expanded: Bool) -> Bool {
        guard !isSearching else { return false }
        if expanded {
            return collapsedGroupIds.remove(groupId) != nil
        }
        return collapsedGroupIds.insert(groupId).inserted
    }

    /// A search found nothing (there are accounts).
    var showsNoResults: Bool {
        isSearching && visibleGroups.isEmpty && !accounts.isEmpty
    }

    /// Shows what `snapshot` read, keeping the query typed meanwhile.
    mutating func apply(_ snapshot: AccountsListingSnapshot) {
        groups = snapshot.groups
        accounts = snapshot.groups.flatMap(\.accounts)
        accountStatuses = snapshot.statuses
    }
}

/// The stored accounts, grouped, and their statuses, read from storage.
struct AccountsListingSnapshot {
    let groups: [AccountProviderGroup]
    let statuses: [String: AccountStatus]

    @MainActor
    static func load(storage: PersistentStorable, statusProvider: AccountStatusProviding) async throws -> AccountsListingSnapshot {
        var accounts: [AccountModel] = try await storage.fetchAll(AccountModel.self)
        // Fill missing rules for legacy accounts.
        for index in accounts.indices { accounts[index].fillMissingRules() }
        let groups = AccountsListing.groups(of: accounts)
        return AccountsListingSnapshot(groups: groups, statuses: statusProvider.statuses(for: groups.flatMap(\.accounts)))
    }
}
