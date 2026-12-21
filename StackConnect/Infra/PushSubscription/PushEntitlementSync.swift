import Foundation
import StackProtocols
import StoreKit

// StackConnect Push billing on the app side (plan `push-billing.md` A1–A2):
// the purchase carries the push service's owner id, and every verified
// transaction of the group is reported to the push service
// (`POST /v1/entitlements`) after a purchase, a restore, a redeemed code,
// every (re-)registration of the device, a `Transaction.updates` change and,
// at launch, whenever StoreKit and the push service disagree. A failed
// report never reaches the user: it is retried on the next launch.

// MARK: - Owner id (A1)

/// The push service's owner id, as the purchase's `appAccountToken`.
protocol PushPurchaseOwnerProviding: Sendable {
    /// The owner id of this device, registering it first when needed;
    /// `nil` when it can't be had now (no push service in this build,
    /// registration failed, not a UUID). Never throws: the purchase goes on
    /// without a token.
    func appAccountToken() async -> UUID?
}

/// The relay's owner id (`PushRelayClienting.ensureRegistered`).
struct RelayPushPurchaseOwner: PushPurchaseOwnerProviding {

    private let relay: @MainActor @Sendable () -> any PushRelayClienting

    init(relay: @escaping @MainActor @Sendable () -> any PushRelayClienting = { BackendEnvironment.pushRelay }) {
        self.relay = relay
    }

    func appAccountToken() async -> UUID? {
        await Self.token(of: relay)
    }

    @MainActor
    private static func token(of relay: @MainActor () -> any PushRelayClienting) async -> UUID? {
        let client = relay()
        guard client.isConfigured else { return nil }
        do {
            let identity = try await client.ensureRegistered(pushToStartToken: nil)
            guard let token = UUID(uuidString: identity.ownerId) else {
                Log.print.error("[PushSubscription] The push service's owner id is not a UUID: no account token")
                return nil
            }
            return token
        } catch {
            Log.print.error("[PushSubscription] Device not registered before the purchase: \(PushRelayError.from(error).category, privacy: .public)")
            return nil
        }
    }
}

// MARK: - Transactions

/// The JWS of this Apple ID's verified StackConnect Push transactions, as
/// the push service checks them.
protocol PushEntitlementTransactionsReading: Sendable {
    /// Every verified, App Store-signed transaction of the group in
    /// `Transaction.currentEntitlements` (at most
    /// `PushRelayEntitlementReport.maxTransactions`); empty without one.
    func currentTransactionJWS() async -> [String]
}

/// StoreKit 2.
struct StoreKitPushEntitlementTransactions: PushEntitlementTransactionsReading {

    var productIDs: Set<String> = Set(PushSubscriptionCatalog.productIDs)

    func currentTransactionJWS() async -> [String] {
        var candidates: [PushEntitlementTransactionCandidate] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, productIDs.contains(transaction.productID) else { continue }
            candidates.append(PushEntitlementTransactionCandidate(jws: result.jwsRepresentation,
                                                                  environment: transaction.environment))
        }
        return PushEntitlementTransactionFilter.reportableJWS(of: candidates)
    }
}

/// A verified transaction of the group, reduced to what deciding whether
/// to report it reads (StoreKit can't run in the unit tests).
struct PushEntitlementTransactionCandidate: Equatable, Sendable {
    let jws: String
    let environment: AppStore.Environment
}

/// Which transactions reach the push service. It accepts only transactions
/// signed by the App Store (Sandbox or Production): a StoreKit testing
/// transaction from Xcode (`.xcode`, signed by a local certificate) makes it
/// refuse the whole report (400), so it is never sent, and never counts as
/// a subscription (`StoreKitPushSubscriptionPurchasing.currentEntitlement`).
enum PushEntitlementTransactionFilter {

    /// The push service checks transactions from these environments.
    static func isReportable(_ environment: AppStore.Environment) -> Bool {
        environment == .production || environment == .sandbox
    }

    /// The JWS of the reportable candidates, in order, at most `limit`.
    static func reportableJWS(of candidates: [PushEntitlementTransactionCandidate],
                              limit: Int = PushRelayEntitlementReport.maxTransactions) -> [String] {
        let reportable = candidates.filter { isReportable($0.environment) }
        let skipped = candidates.count - reportable.count
        if skipped > 0 {
            Log.print.notice("[PushEntitlement] Skipped \(skipped, privacy: .public) transaction(s) not signed by the App Store")
        }
        return Array(reportable.prefix(max(limit, 0)).map(\.jws))
    }
}

// MARK: - Pending report

/// A report that failed, retried on the next launch.
@MainActor
protocol PushEntitlementReportPendingStoring: AnyObject {
    var isPending: Bool { get set }
}

@MainActor
final class PushEntitlementReportPendingStore: PushEntitlementReportPendingStoring {

    static let key = "pushEntitlement.reportPending"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isPending: Bool {
        get { defaults.bool(forKey: Self.key) }
        set { defaults.set(newValue, forKey: Self.key) }
    }
}

// MARK: - Sync

extension Notification.Name {
    /// The push service now delivers to this device after a purchase, a
    /// restore, a redeemed code, a transaction update or the activation
    /// check (never after a registration's report). Lets the work that
    /// waits for an active subscription (a restored backup's hooks,
    /// `BackupPushReconnector`) run without each paywall calling it.
    static let pushEntitlementActivated = Notification.Name("pushEntitlement.activated")
}

/// Why the subscription is reported.
enum PushEntitlementReportTrigger: String, Sendable {
    /// A purchase, a restore or a redeemed code (the paywall, Settings ›
    /// Push's Restore Purchases).
    case store
    /// The device registered with the push service (first time or again).
    case registration
    /// `Transaction.updates`: a renewal, a refund, an expiry.
    case transactionUpdate
    /// The launch check: a report failed before, or StoreKit has a
    /// subscription the push service doesn't know.
    case launch
    /// Settings › Push: "Activating your subscription…", read or retried.
    case activation

    /// The device registers first when it isn't: the user acted (or a
    /// failed report waits). A renewal or a registration never registers.
    var registersDevice: Bool {
        switch self {
        case .store, .launch, .activation: return true
        case .registration, .transactionUpdate: return false
        }
    }
}

/// What a report did.
enum PushEntitlementReportOutcome: Equatable, Sendable {
    case reported(PushRelayEntitlementReport)
    /// Nothing sent: no push service in this build, a unit-test host, or the
    /// device isn't registered and the trigger doesn't register it.
    case skipped
    case failed(PushRelayError)

    /// The push service delivers to this device now.
    var canPush: Bool {
        if case .reported(let report) = self { return report.canPush }
        return false
    }
}

@MainActor
protocol PushEntitlementSyncing: AnyObject {
    /// Reports the subscription now. Never throws: a failure is logged,
    /// tracked (`entitlement_report_failed`) and retried on the next
    /// launch.
    @discardableResult
    func report(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome
    /// The report running (or waiting to run) now, else a new one. For a
    /// caller that only needs the outcome (`canPush`): it shares the report a
    /// registration started instead of sending a second one, and so never
    /// acts before the device moved to its subscription's owner.
    func currentOrNewReport(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome
}

extension PushEntitlementSyncing {
    func currentOrNewReport(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome {
        await report(trigger)
    }
}

/// Reports one at a time; a call while one runs is sent once that one ends
/// (calls meanwhile share it), so a transaction that arrived during a report
/// is never lost.
@MainActor
final class PushEntitlementSync: PushEntitlementSyncing {

    /// The app's sync. Off in a unit-test host (nothing reaches the push
    /// service from the tests).
    static let shared = PushEntitlementSync()

    private let relay: @MainActor () -> any PushRelayClienting
    private let transactions: any PushEntitlementTransactionsReading
    private let entitlement: any PushEntitlementReading
    private let pending: any PushEntitlementReportPendingStoring
    private let analytics: AnalyticsTracking
    private let isEnabled: Bool

    private var running: Task<PushEntitlementReportOutcome, Never>?
    private var queued: Task<PushEntitlementReportOutcome, Never>?
    private var observer: NSObjectProtocol?
    /// The sync registers the device itself: the registration it causes is
    /// reported by the call that caused it, not a second time.
    private var isRegistering = false

    init(relay: @escaping @MainActor () -> any PushRelayClienting = { BackendEnvironment.pushRelay },
         transactions: any PushEntitlementTransactionsReading = StoreKitPushEntitlementTransactions(),
         entitlement: (any PushEntitlementReading)? = nil,
         pending: (any PushEntitlementReportPendingStoring)? = nil,
         analytics: AnalyticsTracking = AnalyticsService.shared,
         isEnabled: Bool = !PushEntitlementSync.isUnitTestHost) {
        self.relay = relay
        self.transactions = transactions
        self.entitlement = entitlement ?? StoreKitPushSubscriptionPurchasing()
        self.pending = pending ?? PushEntitlementReportPendingStore()
        self.analytics = analytics
        self.isEnabled = isEnabled
    }

    nonisolated static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // MARK: Launch

    /// Called once at launch: every registration of the device is reported
    /// from now on, then the launch check runs. A second call does nothing.
    func start(center: NotificationCenter = .default) {
        guard isEnabled, observer == nil else { return }
        observer = center.addObserver(forName: .pushRelayDeviceRegistered, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isRegistering else { return }
                Task { await self.report(.registration) }
            }
        }
        Task { await reconcileOnLaunch() }
    }

    /// A report that failed before is sent again; else, when StoreKit has a
    /// subscription and the push service doesn't deliver to this device,
    /// the subscription is reported.
    func reconcileOnLaunch() async {
        guard isEnabled, relay().isConfigured else { return }
        if pending.isPending {
            Log.print.info("[PushEntitlement] Sending the report that failed before")
            await report(.launch)
            return
        }
        let client = relay()
        guard client.isRegistered, await entitlement.currentEntitlement() != nil else { return }
        do {
            let status = try await client.deviceStatus()
            guard !status.canPush else { return }
            Log.print.notice("[PushEntitlement] Subscribed, but the push service doesn't deliver yet: reporting")
            await report(.launch)
        } catch {
            Log.print.error("[PushEntitlement] Launch check skipped: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    // MARK: Report

    @discardableResult
    func report(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome {
        guard isEnabled else { return .skipped }
        if let queued { return await queued.value }
        if let running {
            let task = Task { [weak self] () -> PushEntitlementReportOutcome in
                _ = await running.value
                guard let self else { return .skipped }
                self.queued = nil
                return await self.run(trigger)
            }
            queued = task
            return await task.value
        }
        return await run(trigger)
    }

    func currentOrNewReport(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome {
        guard isEnabled else { return .skipped }
        if let queued { return await queued.value }
        if let running { return await running.value }
        return await run(trigger)
    }

    private func run(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome {
        let task = Task { await self.perform(trigger) }
        running = task
        let outcome = await task.value
        if running == task { running = nil }
        return outcome
    }

    private func perform(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome {
        let client = relay()
        guard client.isConfigured else { return .skipped }
        if !client.isRegistered {
            guard trigger.registersDevice else { return .skipped }
            isRegistering = true
            defer { isRegistering = false }
            do {
                try await client.ensureRegistered(pushToStartToken: nil)
            } catch {
                return fail(error, trigger: trigger)
            }
        }
        let jws = await transactions.currentTransactionJWS()
        do {
            let report = try await client.reportEntitlements(jws)
            pending.isPending = false
            Log.print.info("[PushEntitlement] Reported (\(trigger.rawValue, privacy: .public)): canPush \(report.canPush, privacy: .public)")
            if report.canPush, trigger != .registration {
                NotificationCenter.default.post(name: .pushEntitlementActivated, object: nil)
            }
            return .reported(report)
        } catch {
            return fail(error, trigger: trigger)
        }
    }

    private func fail(_ error: Error, trigger: PushEntitlementReportTrigger) -> PushEntitlementReportOutcome {
        let relayError = PushRelayError.from(error)
        // A rejected transaction (400 / 422) would fail again as is.
        if relayError.isRetryable || relayError == .notRegistered {
            pending.isPending = true
        }
        Log.print.error("[PushEntitlement] Report failed (\(trigger.rawValue, privacy: .public)): \(relayError.category, privacy: .public)")
        analytics.track(.action(.entitlementReportFailed, on: nil, result: .failure,
                                parameters: relayError.analyticsCategory.parameters))
        return .failed(relayError)
    }
}

extension PushRelayError {
    /// `error_category` of `entitlement_report_failed`.
    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .offline, .network:                    return .network
        case .server, .rateLimited:                 return .server
        case .rejected:                             return .validation
        case .unauthorized, .attestationFailed:     return .forbidden
        case .notConfigured, .notRegistered, .notFound, .notSupported, .invalidResponse: return .unknown
        }
    }
}

// MARK: - Reporter

/// The paywall's and Settings › Push's reporter: the sync, in the
/// background (the flow moves on at once).
struct RelayPushEntitlementReporter: PushEntitlementReporting {

    private let sync: @MainActor @Sendable () -> any PushEntitlementSyncing

    init(sync: @escaping @MainActor @Sendable () -> any PushEntitlementSyncing = { PushEntitlementSync.shared }) {
        self.sync = sync
    }

    func report(_ entitlement: PushEntitlement) async {
        await Self.start(sync)
    }

    @MainActor
    private static func start(_ sync: @MainActor () -> any PushEntitlementSyncing) {
        let target = sync()
        Task { await target.report(.store) }
    }
}

// MARK: - Transaction updates

/// Finishes the StackConnect Push transactions that arrive outside the
/// paywall (renewals, refunds, expiries, Ask to Buy approvals, anything left
/// unfinished by an earlier launch) and reports each change. Created once at
/// launch (`StackConnectApp`); the tips have their own observer
/// (`TipJarTransactionObserver`), which leaves these alone.
final class PushTransactionObserver: Sendable {

    typealias ChangeHandler = @Sendable () async -> Void

    private let task: Task<Void, Never>

    init(productIDs: Set<String> = Set(PushSubscriptionCatalog.productIDs),
         onChange: @escaping ChangeHandler = { await PushTransactionObserver.reportChange() }) {
        task = Task(priority: .background) {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await result in Transaction.updates {
                        await Self.handle(result, productIDs: productIDs, onChange: onChange)
                    }
                }
                group.addTask {
                    for await result in Transaction.unfinished {
                        await Self.handle(result, productIDs: productIDs, onChange: onChange)
                    }
                }
            }
        }
        Log.print.info("[PushEntitlement] Transaction observer started")
    }

    deinit {
        task.cancel()
    }

    /// Only verified transactions of the group are finished and reported.
    /// Unverified ones stay unfinished so StoreKit delivers them again.
    static func shouldHandle(productID: String, isVerified: Bool, productIDs: Set<String>) -> Bool {
        isVerified && productIDs.contains(productID)
    }

    @MainActor
    private static func reportChange() async {
        await PushEntitlementSync.shared.report(.transactionUpdate)
    }

    private static func handle(_ result: VerificationResult<Transaction>, productIDs: Set<String>,
                               onChange: ChangeHandler) async {
        switch result {
        case .verified(let transaction):
            guard shouldHandle(productID: transaction.productID, isVerified: true, productIDs: productIDs) else { return }
            await transaction.finish()
            Log.print.info("[PushEntitlement] Finished a background transaction (revoked: \(transaction.revocationDate != nil, privacy: .public))")
            await onChange()
        case .unverified(let transaction, let error):
            guard productIDs.contains(transaction.productID) else { return }
            Log.print.error("[PushEntitlement] Unverified background transaction: \(error.localizedDescription, privacy: .public)")
        }
    }
}
