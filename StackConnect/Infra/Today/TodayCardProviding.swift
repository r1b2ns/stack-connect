import Foundation

// MARK: - Context

/// What every provider needs to build its cards: the clock and the stored
/// accounts (by id, rules filled). Providers read the rest from storage.
struct TodayContext: Sendable {
    let now: Date
    let accounts: [String: AccountModel]

    init(now: Date, accounts: [String: AccountModel]) {
        self.now = now
        self.accounts = accounts
    }

    /// The accounts of one type.
    func accounts(of provider: ProviderType) -> [AccountModel] {
        accounts.values.filter { $0.providerType == provider }.sorted { $0.createdAt < $1.createdAt }
    }
}

// MARK: - Provider

/// One account type's contribution to Today (plan `today.md` §4). Reads
/// stored data only: never calls the network. A card exists only when there
/// is data behind it, and leaves when its cause ends (§9 rules 4, 5).
/// Not tied to the main actor: Today runs its providers concurrently, off
/// the main thread (accounts with many apps and repositories).
protocol TodayCardProviding: Sendable {
    func cards(context: TodayContext) async -> [TodayCard]
}

// MARK: - Shared rules

/// Rules shared by the review cards and their analytics kind.
enum TodayReviewRules {
    /// A review at or below this rating needs attention while it has no reply.
    static let lowRatingThreshold = 2
    /// A review newer than this shows in New reviews.
    static let newReviewWindow: TimeInterval = 7 * 24 * 3600
    /// A low rating older than this no longer asks for attention.
    static let lowRatingWindow: TimeInterval = 30 * 24 * 3600

    static func isLowRating(_ review: CustomerReviewModel) -> Bool {
        (1...lowRatingThreshold).contains(review.rating)
    }
}

// MARK: - Projects

extension ProjectStore {
    /// `given`, else the storage's store (`store(for:)` lives on the main
    /// actor): lets the providers, which run off it, reach the projects.
    static func store(_ given: (any ProjectStoring)?, for storage: PersistentStorable) async -> any ProjectStoring {
        if let given { return given }
        return await MainActor.run { ProjectStore.store(for: storage) }
    }
}
