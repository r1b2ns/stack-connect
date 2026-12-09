import Foundation

/// Deliveries (plan `today.md` §7): a CI run's build followed in the store,
/// from stored data only (`DeliveryDataLoader`, `DeliveryCorrelator`). The
/// store part only: while CI runs, and once it passed until a build shows
/// up, the run's own card says it (`CodeHostTodayProvider`: the live run
/// card with its stages, then the finished run in Activity); a run whose CI
/// failed is a failed run card.
///
/// | State | Card | Section |
/// |---|---|---|
/// | CI running, waiting for the store | none (the run's card) | |
/// | Processing | delivery | Live |
/// | Ready | delivery | Live for `readyLiveWindow`, then Activity |
/// | Failed processing | delivery | Needs attention until opened, then Activity |
/// | CI failed | none (the run's failed card) | |
///
/// A delivery card stands in for the plain pipeline card of the same run
/// and for the TestFlight build card of its target (`TodayCard.supersedes`),
/// so the run never shows twice. Ended deliveries older than
/// `activityWindow` leave Today.
struct DeliveryTodayProvider: TodayCardProviding {

    static let readyLiveWindow: TimeInterval = 3600
    static let activityWindow: TimeInterval = 24 * 3600

    enum Priority {
        /// Above a failed pipeline (85) and a failed TestFlight build (90).
        static let failed = 95
        /// Above a running pipeline (75).
        static let processing = 82
        static let readyLive = 70
        /// Above a finished pipeline (15).
        static let activity = 30
    }

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared
    var readStateStore: (any TodayReadStateStoring)?

    func cards(context: TodayContext) async -> [TodayCard] {
        guard featureFlags.isEnabled(.today) else { return [] }
        let loader = DeliveryDataLoader(storage: storage, featureFlags: featureFlags)
        let deliveries = await loader.deliveries(now: context.now, accounts: context.accounts)
        guard !deliveries.isEmpty else { return [] }
        let readState = await (readStateStore ?? TodayReadStateStore(storage: storage)).load()
        let runsByRepository = await runs(of: deliveries)
        return deliveries.compactMap { delivery in
            Self.card(for: delivery, readState: readState, runs: runsByRepository[Self.snapshotKey(delivery)] ?? [delivery.run],
                      now: context.now)
        }
    }

    private static func snapshotKey(_ delivery: Delivery) -> String {
        CodeHostRepositorySnapshot.storageId(accountId: delivery.accountId, repositoryId: delivery.repository.id)
    }

    /// Every stored run of each delivery's repository (the pipeline cards
    /// a delivery replaces are computed from them).
    private func runs(of deliveries: [Delivery]) async -> [String: [CodePipelineRun]] {
        var result: [String: [CodePipelineRun]] = [:]
        for delivery in deliveries {
            let key = Self.snapshotKey(delivery)
            guard result[key] == nil else { continue }
            result[key] = ((try? await storage.fetch(CodeHostRepositorySnapshot.self, id: key)) ?? nil)?.runs ?? [delivery.run]
        }
        return result
    }

    // MARK: Card

    /// Whether `delivery` has a card: only once a store build showed up
    /// (processing, ready, failed processing). CI running, CI done without a
    /// build yet and CI failed are the run's own cards.
    static func hasCard(_ delivery: Delivery) -> Bool {
        switch delivery.state {
        case .running, .waitingForStore: return false
        case .processing, .ready:        return true
        case .failed:                    return delivery.run.status != .failed
        }
    }

    /// The card of `delivery`, or `nil` when the run's own card says it
    /// (`hasCard`) or once it left Today. Internal for tests.
    static func card(for delivery: Delivery, readState: TodayReadState, runs: [CodePipelineRun], now: Date) -> TodayCard? {
        guard hasCard(delivery) else { return nil }
        let base = "today.delivery.\(delivery.id)"
        let id: String
        let section: TodaySection
        let priority: Int
        let date: Date
        switch delivery.state {
        case .running, .waitingForStore, .processing:
            id = base
            section = .live
            priority = Priority.processing
            date = delivery.startedAt
        case .ready:
            let ended = delivery.endedAt ?? delivery.startedAt
            guard now.timeIntervalSince(ended) < activityWindow else { return nil }
            id = "\(base).ready"
            let isFresh = now.timeIntervalSince(ended) < readyLiveWindow
            section = isFresh ? .live : .activity
            priority = isFresh ? Priority.readyLive : Priority.activity
            date = ended
        case .failed:
            let ended = delivery.endedAt ?? delivery.startedAt
            guard now.timeIntervalSince(ended) < activityWindow else { return nil }
            id = "\(base).failed"
            let seen = readState.hasSeen(id)
            section = seen ? .activity : .attention
            priority = seen ? Priority.activity : Priority.failed
            date = ended
        }
        let repository = delivery.repository
        return TodayCard(
            id: id,
            section: section,
            priority: priority,
            date: date,
            source: TodaySource(provider: repository.host.providerType, accountId: delivery.accountId),
            dedupeKey: "delivery.\(repository.host.rawValue).\(repository.fullPath).\(delivery.run.id)",
            content: .delivery(delivery),
            destination: .delivery(delivery),
            supersedes: supersededKeys(of: delivery, runs: runs, now: now)
        )
    }

    /// The dedupe keys of the cards this delivery stands in for: the
    /// pipeline card of its run (as `CodeHostTodayProvider` builds it) and
    /// the TestFlight build card of each target.
    static func supersededKeys(of delivery: Delivery, runs: [CodePipelineRun], now: Date) -> Set<String> {
        let snapshot = CodeHostRepositorySnapshot(
            accountId: delivery.accountId, repository: delivery.repository, runs: runs, pullRequests: [], tags: [],
            tagsFirstSeenAt: [:], fetchedAt: now
        )
        var keys = Set(CodeHostTodayProvider.runCards(snapshot: snapshot, now: now).compactMap { card -> String? in
            guard case .pipelineRun(let item) = card.content, item.run.id == delivery.run.id else { return nil }
            return card.dedupeKey
        })
        for target in delivery.targets where target.store == .testFlight {
            keys.insert("testflight.\(target.app.appId).\(target.build.id)")
        }
        return keys
    }
}
