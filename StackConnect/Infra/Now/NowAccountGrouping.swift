import Foundation

// MARK: - Label

/// How a Now section names an account: its name (as the Accounts list shows
/// it) and its provider (the header's icon and colour).
struct NowAccountLabel: Hashable, Sendable {
    let name: String
    let provider: ProviderType
}

// MARK: - Section

/// One account's items in a widget (or its full list). `label` is `nil` when
/// the section draws no header: every item comes from one account, or the
/// items' account is unknown.
struct NowAccountSection<Item>: Identifiable {
    /// `account.<id>`, or `unknown` for the items of no known account.
    let id: String
    /// The account of the section; `nil` for the unknown-account section.
    let accountId: String?
    /// The header's account; `nil`: no header.
    let label: NowAccountLabel?
    let items: [Item]
}

extension NowAccountSection: Equatable where Item: Equatable {}

// MARK: - Directory

/// The stored accounts' labels, by account id, so a widget can group its
/// items by account (plan `now-tab.md`). Built by the ViewModels from the
/// accounts they already load; the views only read it. Pure.
struct NowAccountDirectory: Hashable, Sendable {

    private let labels: [String: NowAccountLabel]

    init(labels: [String: NowAccountLabel] = [:]) {
        self.labels = labels
    }

    init(accounts: [String: AccountModel]) {
        self.labels = accounts.mapValues { NowAccountLabel(name: $0.name, provider: $0.providerType) }
    }

    /// No account known: nothing is grouped (the Widgets gallery's previews).
    static let empty = NowAccountDirectory()

    func label(for accountId: String?) -> NowAccountLabel? {
        accountId.flatMap { labels[$0] }
    }

    /// `items` by account. With at most one known account among them: one
    /// section without a header (nothing to tell apart). With two or more:
    /// one section per account, in the order the accounts first appear, the
    /// items keeping their order; the items of no known account (`nil` id,
    /// or an account no longer stored) share one header-less section placed
    /// where the first of them appears. Group after capping a widget's items,
    /// so the widget shows the same items grouped or not.
    func sections<Item>(_ items: [Item], accountId: (Item) -> String?) -> [NowAccountSection<Item>] {
        guard !items.isEmpty else { return [] }
        let known = Set(items.compactMap { item in accountId(item).flatMap { labels[$0] == nil ? nil : $0 } })
        guard known.count > 1 else {
            return [NowAccountSection(id: "all", accountId: nil, label: nil, items: items)]
        }
        let unknownKey = "unknown"
        var order: [String] = []
        var grouped: [String: [Item]] = [:]
        for item in items {
            let key = accountId(item).flatMap { known.contains($0) ? "account.\($0)" : nil } ?? unknownKey
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(item)
        }
        return order.map { key in
            let id = key == unknownKey ? nil : String(key.dropFirst("account.".count))
            return NowAccountSection(id: key, accountId: id, label: label(for: id), items: grouped[key] ?? [])
        }
    }
}

// MARK: - Grouped kinds

extension NowWidgetKind {
    /// The kinds whose items are grouped by account when they come from more
    /// than one. Not: Numbers (a grid of totals), Ratings (one aggregate),
    /// Realtime / Stability / Remote Config (one pinned Firebase project),
    /// Project spotlight (one project).
    var groupsByAccount: Bool {
        switch self {
        case .live, .attention, .activity, .reviews,
             .releaseRadar, .betaFeedback, .expirations, .pipelinesHealth, .pullRequests:
            return true
        default:
            return false
        }
    }
}
