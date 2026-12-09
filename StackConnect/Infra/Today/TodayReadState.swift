import Foundation

// MARK: - Read state

/// What the user has already seen of Today (plan `today.md` §4, §9 rule 7):
/// when Today was last opened and the cards opened since. Saved through
/// `PersistentStorable` under `today.readState`.
struct TodayReadState: Codable, Hashable, Sendable {
    /// The most card ids kept; the oldest are dropped first.
    static let seenCardIdsCap = 500

    var lastOpenedAt: Date?
    /// Opened cards, oldest first (an ordered list so the cap drops the
    /// oldest).
    private(set) var seenCardIds: [String]

    init(lastOpenedAt: Date? = nil, seenCardIds: [String] = []) {
        self.lastOpenedAt = lastOpenedAt
        self.seenCardIds = Array(seenCardIds.suffix(Self.seenCardIdsCap))
    }

    static let empty = TodayReadState()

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
