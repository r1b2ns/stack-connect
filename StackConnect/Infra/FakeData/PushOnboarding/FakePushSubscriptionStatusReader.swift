#if DEBUG
import Foundation

/// Settings › Push's "Subscription" section without the App Store: the DEBUG
/// fake data mode's answer (an active Yearly free trial, so the section has
/// content) and the unit tests' double. Counts its reads; `status` can be
/// changed between reads (a change made in Apple's sheet).
final class FakePushSubscriptionStatusReader: PushSubscriptionStatusReading, @unchecked Sendable {

    private let lock = NSLock()
    private var storedStatus: PushSubscriptionStatus?
    private var storedError: Error?
    private var storedReadCount = 0

    var status: PushSubscriptionStatus? {
        get { lock.withLock { storedStatus } }
        set { lock.withLock { storedStatus = newValue } }
    }

    /// Thrown by the next reads while set (the App Store unreachable).
    var error: Error? {
        get { lock.withLock { storedError } }
        set { lock.withLock { storedError = newValue } }
    }

    var readCount: Int { lock.withLock { storedReadCount } }

    init(status: PushSubscriptionStatus? = nil, error: Error? = nil) {
        self.storedStatus = status
        self.storedError = error
    }

    /// The fake data mode's subscription: Yearly, in its free trial, ending
    /// `PushSubscriptionCatalog.trialDays` days from today.
    static func yearlyTrial(now: Date = Date()) -> FakePushSubscriptionStatusReader {
        FakePushSubscriptionStatusReader(status: PushSubscriptionStatus(
            plan: .yearly, state: .freeTrial(endsAt: FakePushSubscriptionPurchasing.trialEnds(from: now))))
    }

    func currentStatus() async throws -> PushSubscriptionStatus? {
        let (status, error) = lock.withLock { () -> (PushSubscriptionStatus?, Error?) in
            storedReadCount += 1
            return (storedStatus, storedError)
        }
        if let error { throw error }
        return status
    }
}
#endif
