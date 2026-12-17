import Foundation

// MARK: - Read state

/// What the user has already seen of Today (plan `today.md` §4, §9 rule 7):
/// when Today was last opened and the cards opened since. Saved through
/// `PersistentStorable` under `today.readState`.
struct TodayReadState: Codable, Hashable, Sendable {
    /// The most card ids kept; the oldest are dropped first.
    static let seenCardIdsCap = 500
    /// The most dismissed ids kept (plan `now-tab.md` §3.1); the oldest are
    /// dropped first. Safe because an id names one occurrence of an event
    /// (§3.2): one old enough to be dropped has long left Live and Needs
    /// attention.
    static let dismissedCardIdsCap = 1_000

    var lastOpenedAt: Date?
    /// Opened cards, oldest first (an ordered list so the cap drops the
    /// oldest).
    private(set) var seenCardIds: [String]
    /// Cards swiped away on Now or a full list (Live, Needs attention),
    /// oldest first. A dismissed card never comes back; a new event has a
    /// new id, so it shows.
    private(set) var dismissedCardIds: [String]

    init(lastOpenedAt: Date? = nil, seenCardIds: [String] = [], dismissedCardIds: [String] = []) {
        self.lastOpenedAt = lastOpenedAt
        self.seenCardIds = Array(seenCardIds.suffix(Self.seenCardIdsCap))
        self.dismissedCardIds = Array(dismissedCardIds.suffix(Self.dismissedCardIdsCap))
    }

    static let empty = TodayReadState()

    // States saved before dismissing existed have no `dismissedCardIds`:
    // they still load, with nothing dismissed.
    private enum CodingKeys: String, CodingKey {
        case lastOpenedAt, seenCardIds, dismissedCardIds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            lastOpenedAt: try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt),
            seenCardIds: try container.decodeIfPresent([String].self, forKey: .seenCardIds) ?? [],
            dismissedCardIds: try container.decodeIfPresent([String].self, forKey: .dismissedCardIds) ?? []
        )
    }

    func hasSeen(_ cardId: String) -> Bool {
        seenCardIds.contains(cardId)
    }

    /// Marks `cardId` opened (moved to the newest end), dropping the oldest
    /// ids past the cap.
    mutating func markSeen(_ cardId: String) {
        seenCardIds.removeAll { $0 == cardId }
        seenCardIds.append(cardId)
        if seenCardIds.count > Self.seenCardIdsCap {
            seenCardIds.removeFirst(seenCardIds.count - Self.seenCardIdsCap)
        }
    }

    func isDismissed(_ cardId: String) -> Bool {
        dismissedCardIds.contains(cardId)
    }

    /// Dismisses `cardId` (moved to the newest end), dropping the oldest ids
    /// past the cap.
    mutating func dismiss(_ cardId: String) {
        dismissedCardIds.removeAll { $0 == cardId }
        dismissedCardIds.append(cardId)
        if dismissedCardIds.count > Self.dismissedCardIdsCap {
            dismissedCardIds.removeFirst(dismissedCardIds.count - Self.dismissedCardIdsCap)
        }
    }

    /// Undo of a dismissal: the card shows again.
    mutating func undismiss(_ cardId: String) {
        dismissedCardIds.removeAll { $0 == cardId }
    }
}

// MARK: - Store

/// Loads and saves `TodayReadState`.
protocol TodayReadStateStoring: Sendable {
    func load() async -> TodayReadState
    func save(_ state: TodayReadState) async
}

/// `TodayReadState` in `PersistentStorable` (`today.readState`). A failed
/// read is an empty state (nothing seen); a failed write is logged.
struct TodayReadStateStore: TodayReadStateStoring {

    static let storageId = "today.readState"

    let storage: PersistentStorable

    func load() async -> TodayReadState {
        do {
            return try await storage.fetch(TodayReadState.self, id: Self.storageId) ?? .empty
        } catch {
            Log.print.error("[Today] Read state load failed: \(error.localizedDescription, privacy: .public)")
            return .empty
        }
    }

    func save(_ state: TodayReadState) async {
        do {
            try await storage.save(state, id: Self.storageId)
        } catch {
            Log.print.error("[Today] Read state save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Queue

/// Every write to the stored read state, in the order it was asked, one at a
/// time (read, change, save), shared by Now, the full lists and All activity:
/// two screens' writes can't overwrite each other (a "seen" write dropping a
/// dismissed id), and a dismissal and its Undo land in order. A read waits
/// for the writes asked before it, so a screen never reads back a state
/// older than what it wrote.
@MainActor
final class TodayReadStateQueue {

    /// The app's one queue: every screen's writes go through it.
    static let shared = TodayReadStateQueue()

    /// The last write asked; the next one waits for it.
    private(set) var pendingWrite: Task<Void, Never>?

    /// Queues `change` on the stored state. The returned task ends once it
    /// is saved.
    @discardableResult
    func update(_ store: TodayReadStateStoring,
                _ change: @escaping @Sendable (inout TodayReadState) -> Void) -> Task<Void, Never> {
        let previous = pendingWrite
        let task = Task {
            await previous?.value
            var stored = await store.load()
            change(&stored)
            await store.save(stored)
        }
        pendingWrite = task
        return task
    }

    /// The stored state once every write asked so far is saved (a write
    /// asked while reading is waited for too).
    func load(_ store: TodayReadStateStoring) async -> TodayReadState {
        while true {
            let pending = pendingWrite
            await pending?.value
            let state = await store.load()
            if pendingWrite == pending { return state }
        }
    }
}
