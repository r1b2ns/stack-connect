import Foundation

/// Records deliveries after the stored data changed: the sync's delivery
/// step and Today's live refresh.
@MainActor
protocol DeliveryRecording: AnyObject {
    /// Updates `DeliveryMemory` and, when `notifies`, posts the deliveries
    /// that just ended. Returns the deliveries it notified.
    @discardableResult
    func record(notifies: Bool) async -> [Delivery]
}

/// Tells the user a delivery ended (the "fake push").
@MainActor
protocol DeliveryNotifying {
    func notifyEnded(_ deliveries: [Delivery]) async
}

/// `LocalNotificationService`: posts only while notifications are allowed.
struct LocalDeliveryNotifier: DeliveryNotifying {
    func notifyEnded(_ deliveries: [Delivery]) async {
        await LocalNotificationService.scheduleDeliveries(deliveries)
    }
}

/// Keeps `DeliveryMemory` current (plan `today.md` §7) and notifies each
/// delivery's end (ready or failed) once:
/// - a delivery is remembered ended the first time it is seen ended, whether
///   it was notified or not (a foreground sync shows it on screen instead);
/// - deliveries already ended on the first record are never notified (no
///   burst after an update or the first sync);
/// - an end older than `notifyWindow` is not news any more.
@MainActor
final class DeliveryRecorder: DeliveryRecording {

    static let notifyWindow: TimeInterval = 6 * 3600

    private let storage: PersistentStorable
    private let featureFlags: FeatureFlags
    private let projects: (any ProjectStoring)?
    private let notifier: any DeliveryNotifying
    private let now: () -> Date

    init(
        storage: PersistentStorable,
        featureFlags: FeatureFlags = .shared,
        projects: (any ProjectStoring)? = nil,
        notifier: (any DeliveryNotifying)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.featureFlags = featureFlags
        self.projects = projects
        self.notifier = notifier ?? LocalDeliveryNotifier()
        self.now = now
    }

    @discardableResult
    func record(notifies: Bool) async -> [Delivery] {
        guard featureFlags.isEnabled(.today) else { return [] }
        let date = now()
        let loader = DeliveryDataLoader(storage: storage, featureFlags: featureFlags, projects: projects)
        let context = await loader.loadContext()
        let deliveries = context.links.isEmpty
            ? []
            : DeliveryCorrelator.deliveries(await loader.input(context: context, now: date))

        var memory = context.memory
        let isFirstRecord = memory.initializedAt == nil
        var ended: [Delivery] = []
        for delivery in deliveries {
            memory.rememberMatches(of: delivery, at: date)
            guard !delivery.state.isInProgress, let endedAt = delivery.endedAt,
                  memory.endedDeliveries[delivery.id] == nil else { continue }
            memory.endedDeliveries[delivery.id] = date
            if !isFirstRecord, date.timeIntervalSince(endedAt) <= Self.notifyWindow {
                ended.append(delivery)
            }
        }
        if isFirstRecord { memory.initializedAt = date }
        memory.prune(now: date)
        if memory != context.memory {
            do {
                try await storage.save(memory, id: DeliveryMemory.storageId)
            } catch {
                Log.print.error("[Today] Saving the delivery memory failed: \(error.localizedDescription)")
            }
        }

        guard notifies, !ended.isEmpty else { return [] }
        Log.print.info("[Today] \(ended.count) delivery(ies) ended: notifying")
        await notifier.notifyEnded(ended)
        return ended
    }
}
