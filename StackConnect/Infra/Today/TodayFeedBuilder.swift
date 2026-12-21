import Foundation

// MARK: - Account state

/// How one account's data stands for Today: ready (its stored data shows),
/// loading for the first time (skeleton) or failed at its last sync
/// (discreet "Try again" row).
struct TodayAccountState: Identifiable, Hashable, Sendable {
    enum Status: Hashable, Sendable {
        case ready
        /// Never synced and syncing now: skeleton cards (prototype board 6).
        case firstLoad
        /// Its last sync failed (`SyncMetadata.lastError`).
        case failed
        /// Its personal sign-in (Apple ID, Google) must be entered again:
        /// missing on this device (restored from a backup) or expired. The
        /// top of Now shows a "Sign in again" row that opens the reconnect
        /// wizard.
        case signInRequired
    }

    let id: String
    let name: String
    let provider: ProviderType
    let status: Status
}

/// Decides `TodayAccountState.Status` from what the sync stored and what
/// it is doing now. Pure.
enum TodayAccountStateResolver {

    /// - Parameters:
    ///   - metadata: the accounts' `SyncMetadata` (`sync.account.<id>`), by id.
    ///   - inProgress: the accounts the running sync is on.
    ///   - signInAccountIds: accounts that need their sign-in again
    ///     (`TodaySignInCards.signInAccountIds`): their failed sync is not a
    ///     "Try again" row, the "Sign in again" card says what to do.
    ///   - signInRequiredIds: accounts whose sign-in must be entered again
    ///     now (`TodaySignInCards.signInRequiredAccountIds`, not while the
    ///     app reconnects on its own): `.signInRequired`.
    static func states(
        accounts: [AccountModel],
        metadata: [String: SyncMetadata],
        inProgress: Set<String>,
        signInAccountIds: Set<String> = [],
        signInRequiredIds: Set<String> = []
    ) -> [TodayAccountState] {
        accounts
            .sorted { $0.createdAt < $1.createdAt }
            .map { account in
                let stored = metadata[account.id]
                let status: TodayAccountState.Status
                if signInRequiredIds.contains(account.id) {
                    // Nothing syncs until the sign-in is entered again.
                    status = .signInRequired
                } else if stored == nil, inProgress.contains(account.id) {
                    status = .firstLoad
                } else if stored?.lastError != nil, !inProgress.contains(account.id),
                          !signInAccountIds.contains(account.id) {
                    status = .failed
                } else {
                    status = .ready
                }
                return TodayAccountState(id: account.id, name: account.name, provider: account.providerType, status: status)
            }
    }
}

// MARK: - Feed

/// One card on screen, with its "new" mark.
struct TodayFeedCard: Identifiable, Hashable {
    let card: TodayCard
    /// Happened after Today was last opened and never opened (§9 rule 7).
    let isNew: Bool

    var id: String { card.id }
}

/// One section: what its widget shows on Now and its full list.
struct TodayFeedSection: Identifiable, Hashable {
    let section: TodaySection
    /// The first `section.limit` cards: what the widget shows.
    let cards: [TodayFeedCard]
    /// Every card of the section, in the same order (the full-list screen).
    let allCards: [TodayFeedCard]

    init(section: TodaySection, cards: [TodayFeedCard], allCards: [TodayFeedCard]) {
        self.section = section
        self.cards = cards
        self.allCards = allCards
    }

    var id: Int { section.rawValue }
    /// The "See all · N" count.
    var total: Int { allCards.count }
    /// Cards past the limit (not shown on Now).
    var hiddenCount: Int { allCards.count - cards.count }
    /// "See all · N": every list widget, whatever the count.
    var canSeeAll: Bool { section.allowsSeeAll && !allCards.isEmpty }
}

/// How fresh the stored data is, shown under the title.
enum TodayFreshness: Hashable {
    /// Offline: the data is as of the last sync, `minutes` ago.
    case updated(minutesAgo: Int)
}

/// The summary line under the title.
struct TodaySummary: Hashable {
    let liveCount: Int
    let attentionCount: Int
    let newCount: Int

    var isQuiet: Bool { liveCount == 0 && attentionCount == 0 }
}

/// Today as the screen shows it. Built by `TodayFeedBuilder`.
struct TodayFeed: Hashable {
    /// Non-empty sections, in screen order.
    var sections: [TodayFeedSection]
    /// No account at all: one card that explains Today and opens the
    /// account wizard (§9 rule 8).
    var showsNoAccountsCard: Bool
    /// Accounts loading for the first time (skeleton cards).
    var loadingAccounts: [TodayAccountState]
    /// Accounts whose sync failed (§9 rule 9).
    var failedAccounts: [TodayAccountState]
    /// Accounts whose sign-in must be entered again: one "Sign in again"
    /// row each at the top of Now.
    var signInAccounts: [TodayAccountState] = []
    /// Offline: "Updated N min ago" (§9 rule 10).
    var freshness: TodayFreshness?
    var summary: TodaySummary

    static let empty = TodayFeed(
        sections: [], showsNoAccountsCard: false, loadingAccounts: [], failedAccounts: [],
        freshness: nil, summary: TodaySummary(liveCount: 0, attentionCount: 0, newCount: 0)
    )

    /// Accounts exist and nothing is loading, but no card has data: the
    /// "all quiet" state.
    var isQuiet: Bool {
        !showsNoAccountsCard && sections.isEmpty && loadingAccounts.isEmpty
    }

    func section(_ section: TodaySection) -> TodayFeedSection? {
        sections.first { $0.section == section }
    }
}

// MARK: - Builder

/// Assembles Today from the providers' cards (plan `today.md` §9). A pure
/// function: same input, same feed.
enum TodayFeedBuilder {

    struct Input {
        var cards: [TodayCard]
        var readState: TodayReadState
        /// Every stored account's state; empty means no account.
        var accounts: [TodayAccountState]
        /// The accounts could be read at least once (keeps the no-accounts
        /// card from flashing before the first load).
        var hasLoadedAccounts: Bool = true
        var isOffline: Bool = false
        /// The last finished sync of any account.
        var lastUpdatedAt: Date?
        var now: Date
    }

    static func build(_ input: Input) -> TodayFeed {
        // Rule 8: no account, one card.
        if input.hasLoadedAccounts && input.accounts.isEmpty {
            return TodayFeed(
                sections: [], showsNoAccountsCard: true, loadingAccounts: [], failedAccounts: [],
                freshness: nil, summary: TodaySummary(liveCount: 0, attentionCount: 0, newCount: 0)
            )
        }

        // Dismissed cards leave before anything is counted or cut, so the
        // next card moves up into the widget (plan `now-tab.md` §3.1).
        let unique = visible(input.cards, readState: input.readState)
        var sections: [TodayFeedSection] = []
        var newCount = 0
        for section in TodaySection.allCases {
            let cards = sorted(unique.filter { $0.section == section })
            // Rule 4: an empty section is not shown.
            guard !cards.isEmpty else { continue }
            // The full list is kept (the full-list screen); the widget shows
            // the first `limit`.
            let all = cards.map { card in
                TodayFeedCard(card: card, isNew: isNew(card, readState: input.readState))
            }
            let shown = Array(all.prefix(section.limit))
            newCount += shown.filter(\.isNew).count
            sections.append(TodayFeedSection(section: section, cards: shown, allCards: all))
        }

        let summary = TodaySummary(
            liveCount: unique.filter { $0.section == .live }.count,
            attentionCount: unique.filter { $0.section == .attention }.count,
            newCount: newCount
        )
        return TodayFeed(
            sections: sections,
            showsNoAccountsCard: false,
            loadingAccounts: input.accounts.filter { $0.status == .firstLoad },
            failedAccounts: input.accounts.filter { $0.status == .failed },
            signInAccounts: input.accounts.filter { $0.status == .signInRequired },
            freshness: freshness(isOffline: input.isOffline, lastUpdatedAt: input.lastUpdatedAt, now: input.now),
            summary: summary
        )
    }

    // MARK: Rules

    /// Rule 3: priority, then newest, then id (stable).
    static func sorted(_ cards: [TodayCard]) -> [TodayCard] {
        cards.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.id < rhs.id
        }
    }

    /// Rule 6, first: a card another card stands in for (`supersedes`)
    /// leaves, whatever its section.
    static func withoutSuperseded(_ cards: [TodayCard]) -> [TodayCard] {
        let superseded = cards.reduce(into: Set<String>()) { $0.formUnion($1.supersedes) }
        guard !superseded.isEmpty else { return cards }
        return cards.filter { card in
            guard let key = card.dedupeKey else { return true }
            return !superseded.contains(key)
        }
    }

    /// Rule 6: one card per id, and one per `dedupeKey`: the card of the
    /// section with the best `dedupeRank` stays (Needs attention beats
    /// Activity and New reviews), then the higher priority, then the newer.
    static func deduplicated(_ cards: [TodayCard]) -> [TodayCard] {
        var bestByKey: [String: TodayCard] = [:]
        for card in cards {
            let key = card.dedupeKey.map { "key:\($0)" } ?? "id:\(card.id)"
            guard let current = bestByKey[key] else {
                bestByKey[key] = card
                continue
            }
            if isPreferred(card, over: current) { bestByKey[key] = card }
        }
        // A card id seen twice under different keys: keep the first kept.
        var seenIds = Set<String>()
        return sorted(Array(bestByKey.values)).filter { seenIds.insert($0.id).inserted }
    }

    private static func isPreferred(_ card: TodayCard, over other: TodayCard) -> Bool {
        if card.section.dedupeRank != other.section.dedupeRank { return card.section.dedupeRank < other.section.dedupeRank }
        if card.priority != other.priority { return card.priority > other.priority }
        if card.date != other.date { return card.date > other.date }
        return card.id < other.id
    }

    /// The cards Now and the full lists show: superseded ones out, then the
    /// dismissed ones, then one per dedupe key. Dismissed ids leave *before*
    /// deduplicating, so dismissing a Needs attention card hides only that
    /// card: its Activity twin (which can't be dismissed) shows instead.
    static func visible(_ cards: [TodayCard], readState: TodayReadState) -> [TodayCard] {
        deduplicated(withoutDismissed(withoutSuperseded(cards), readState: readState))
    }

    /// Cards the user dismissed (Live, Needs attention) leave Now and the
    /// full lists alike.
    static func withoutDismissed(_ cards: [TodayCard], readState: TodayReadState) -> [TodayCard] {
        guard !readState.dismissedCardIds.isEmpty else { return cards }
        let dismissed = Set(readState.dismissedCardIds)
        return cards.filter { !dismissed.contains($0.id) }
    }

    /// Rule 7: after the last opening and never opened. Before the first
    /// opening nothing is "new" (a first visit would otherwise mark it all).
    static func isNew(_ card: TodayCard, readState: TodayReadState) -> Bool {
        guard card.section.marksNew, let lastOpenedAt = readState.lastOpenedAt else { return false }
        return card.date > lastOpenedAt && !readState.hasSeen(card.id)
    }

    /// Rule 10: offline, the age of the stored data.
    static func freshness(isOffline: Bool, lastUpdatedAt: Date?, now: Date) -> TodayFreshness? {
        guard isOffline, let lastUpdatedAt else { return nil }
        return .updated(minutesAgo: max(0, Int(now.timeIntervalSince(lastUpdatedAt) / 60)))
    }
}
