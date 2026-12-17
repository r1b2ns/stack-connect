import Foundation

// Compiled into the app and the Notification Service Extension (project.yml
// lists this file in its sources): the extension appends an event for each
// revenue alert it resolves, the app reads them (the per-app Revenue
// screen). Keep it free of app types and cheap: plain Foundation and one
// small JSON file, so the extension stays far from its ~24 MB limit.
//
// Nothing here comes from a request: the events are the revenue alerts this
// device received (App Store Server Notifications V2 and Google Play
// Real-time developer notifications, worded by StackConnect's push
// service). Alerts that reached another device, or arrived before alerts
// were on, are not here.

/// The store a revenue event came from.
enum RevenueEventProvider: String, Codable, CaseIterable, Sendable, Hashable {
    case appStore
    case googlePlay
}

/// What happened, as the Revenue screen counts it. Never rename a raw
/// value: it is stored.
enum RevenueEventKind: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case newSubscription
    case renewal
    case purchase
    case refund
    case cancellation
    case billingProblem

    var id: String { rawValue }

    /// `nil` for the kinds never stored: App Store Connect's test
    /// notification and events the device can't name.
    init?(_ kind: AppStoreRevenueEventKind) {
        switch kind {
        case .newSubscription: self = .newSubscription
        case .renewal:         self = .renewal
        case .purchase:        self = .purchase
        case .refund:          self = .refund
        case .cancellation:    self = .cancellation
        case .billingProblem:  self = .billingProblem
        case .test, .unknown:  return nil
        }
    }

    /// Money in (+1), money out (-1), or no money (0: a cancellation, a
    /// billing problem).
    var sign: Int {
        switch self {
        case .newSubscription, .renewal, .purchase: return 1
        case .refund:                               return -1
        case .cancellation, .billingProblem:        return 0
        }
    }

    /// A sale: what Google Play's headline counts.
    var isSale: Bool { sign > 0 }
}

/// One revenue alert this device received.
struct RevenueEvent: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Stable across a duplicate delivery of the same alert: the
    /// transaction / order id when the push carries one, else the
    /// notification's identifier.
    let id: String
    let provider: RevenueEventProvider
    /// The app's local account id.
    let accountId: String
    /// The App Store Connect app id, or the Google Play package name.
    let appId: String
    let kind: RevenueEventKind
    var productId: String?
    /// Milliunits of `currency` (9990 = 9.99). App Store only: Google
    /// Play's notifications carry no price.
    var price: Int64?
    /// ISO 4217 (App Store only).
    var currency: String?
    /// ISO 3166-1 alpha-3 (App Store only).
    var storefront: String?
    /// Apple's transaction id, when the push carries it.
    var transactionId: String?
    /// Google Play's order id, when the push carries it.
    var orderId: String?
    /// A sandbox (test) purchase: no real money.
    var isSandbox: Bool
    /// When it happened: Google Play's event time when sent, else when the
    /// device received the alert.
    let date: Date

    init(id: String, provider: RevenueEventProvider, accountId: String, appId: String, kind: RevenueEventKind,
         productId: String? = nil, price: Int64? = nil, currency: String? = nil, storefront: String? = nil,
         transactionId: String? = nil, orderId: String? = nil, isSandbox: Bool = false, date: Date) {
        self.id = id
        self.provider = provider
        self.accountId = accountId
        self.appId = appId
        self.kind = kind
        self.productId = productId
        self.price = price
        self.currency = currency
        self.storefront = storefront
        self.transactionId = transactionId
        self.orderId = orderId
        self.isSandbox = isSandbox
        self.date = date
    }
}

/// The revenue events of this device: one JSON file in the App Group
/// container (`PushAlerts/revenue-events.json`, or under
/// `AppStoreHookDirectory.directoryOverride` in the DEBUG fake data mode),
/// next to the hook directories. Reads never throw (a missing or unreadable
/// file is no event); writes are coordinated and atomic, keep the file
/// small (events older than `maxAge` go, then the oldest past `maxCount`)
/// and skip an event whose id is already stored.
struct RevenueEventStore: Sendable {

    static let fileName = "revenue-events.json"
    /// The Revenue screen shows 7 days at most: a month is plenty.
    static let maxAge: TimeInterval = 30 * 24 * 60 * 60
    static let maxCount = 2000

    /// The App Group file (or the override); `nil` when the container is
    /// unavailable.
    static var defaultFileURL: URL? {
        AppStoreHookDirectory.defaultFileURL?.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    static var shared: RevenueEventStore { RevenueEventStore(fileURL: defaultFileURL) }

    let fileURL: URL?

    init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    private struct File: Codable {
        var events: [RevenueEvent]
    }

    // MARK: - Read

    /// Every stored event, newest first.
    func allEvents() -> [RevenueEvent] {
        guard let fileURL else { return [] }
        var events: [RevenueEvent] = []
        coordinate(reading: fileURL) { url in
            events = Self.decode(try? Data(contentsOf: url))
        }
        return events
    }

    /// The events of one app of one store, newest first.
    func events(provider: RevenueEventProvider, accountId: String, appId: String) -> [RevenueEvent] {
        allEvents().filter { $0.provider == provider && $0.accountId == accountId && $0.appId == appId }
    }

    // MARK: - Write

    /// Adds `events` (an id already stored is skipped), prunes, writes.
    /// Returns how many were added.
    @discardableResult
    func append(_ events: [RevenueEvent], now: Date = Date()) throws -> Int {
        guard let fileURL, !events.isEmpty else { return 0 }
        var added = 0
        var failure: Error?
        coordinate(writing: fileURL) { url in
            var stored = Self.decode(try? Data(contentsOf: url))
            var ids = Set(stored.map(\.id))
            for event in events where !ids.contains(event.id) {
                ids.insert(event.id)
                stored.append(event)
                added += 1
            }
            guard added > 0 else { return }
            do {
                try Self.write(Self.pruned(stored, now: now), to: url)
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
        return added
    }

    /// Adds one event; `false` when its id was already stored.
    @discardableResult
    func append(_ event: RevenueEvent, now: Date = Date()) throws -> Bool {
        try append([event], now: now) > 0
    }

    /// Removes the events of `accountId` (the account was deleted).
    func removeEvents(accountId: String) throws {
        guard let fileURL else { return }
        var failure: Error?
        coordinate(writing: fileURL) { url in
            let stored = Self.decode(try? Data(contentsOf: url))
            let kept = stored.filter { $0.accountId != accountId }
            guard kept.count != stored.count else { return }
            do {
                try Self.write(kept, to: url)
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
    }

    /// Newest first, nothing older than `maxAge`, at most `maxCount`.
    static func pruned(_ events: [RevenueEvent], now: Date) -> [RevenueEvent] {
        let oldest = now.addingTimeInterval(-maxAge)
        let recent = events.filter { $0.date >= oldest }.sorted { $0.date > $1.date }
        return Array(recent.prefix(maxCount))
    }

    // MARK: - File

    private static func decode(_ data: Data?) -> [RevenueEvent] {
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let events = (try? decoder.decode(File.self, from: data))?.events ?? []
        return events.sorted { $0.date > $1.date }
    }

    private static func write(_ events: [RevenueEvent], to url: URL) throws {
        if events.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(File(events: events))
        // Written by the Notification Service Extension while the device is
        // locked after the first unlock (pushes arrive locked).
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The app and the extension never write at the same time: a
    /// coordinated read-modify-write. A failed coordination still runs
    /// `body` on the plain URL (best effort, the write itself is atomic).
    private func coordinate(writing url: URL, _ body: (URL) -> Void) {
        var coordinationError: NSError?
        var ran = false
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { url in
            ran = true
            body(url)
        }
        if !ran { body(url) }
    }

    private func coordinate(reading url: URL, _ body: (URL) -> Void) {
        var coordinationError: NSError?
        var ran = false
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            ran = true
            body(url)
        }
        if !ran { body(url) }
    }
}
