#if DEBUG
import Foundation

/// The DEBUG fake data mode's revenue (the per-app Revenue screen, flag
/// `ciLiveActivity`): revenue alerts on for Northwind's Trailhead on the App
/// Store and for the Northwind Google Play account, and a month of revenue
/// events for both, every kind, written into the fake data folder at every
/// launch (so Today always has events).
///
/// UI test states (`-StackFakeData YES -featureFlag.ciLiveActivity YES`):
/// - App Store, populated: Northwind Labs › Trailhead › Revenue.
/// - Google Play, populated (`-featureFlag.googlePlayAccounts YES`):
///   Northwind Labs (Google Play) › Trailhead › Revenue.
/// - Alerts off: Northwind Labs › Ledger Pocket › Revenue (no revenue hook).
/// - Apple ID gate (`-StackFakeAppleIdSession YES
///   -featureFlag.appleIdSignIn YES`): Jordan Avery (Personal) › Tide
///   Tables › Revenue. With `-featureFlag.appleIdSignIn NO` that account's
///   apps have no Revenue row.
enum FakeRevenueCatalog {

    static let appStoreHookId = "fake-revenue-trailhead"
    static let playHookId = "fake-play-revenue-northwind"

    static var appStoreAppId: String { FakeAppStoreConnectCatalog.trailhead.id }
    static var playPackageName: String { FakeGooglePlayCatalog.trailhead.packageName }

    /// Never reached: the fake relay's revenue hook URL, to match the fake
    /// App Store Server Notifications URLs.
    static var appStoreHookURL: String { "https://relay.invalid/revenue/\(appStoreHookId)" }

    /// Turns revenue alerts on for the demo apps and writes their events.
    /// `webhooks` (the fake App Store Connect) gets the hook's URL as the
    /// app's server notification URLs, so Settings › Push keeps the alerts
    /// on when it reads them back.
    @MainActor
    static func seed(clock: FakeClock, includesGooglePlay: Bool, webhooks: InMemoryAppStoreWebhookManager) {
        do {
            try AppStoreRevenueHookDirectory.shared.write(merging(AppStoreRevenueHookDirectory.shared.allEntries(),
                                                                  appStoreEntry(clock: clock)))
            webhooks.serverNotificationURLsByApp[appStoreAppId] = AppStoreServerNotificationURLs(
                productionUrl: appStoreHookURL, productionVersion: "V2", sandboxUrl: appStoreHookURL, sandboxVersion: "V2"
            )
            if includesGooglePlay {
                var play = GooglePlayRevenueHookDirectory.shared.allEntries().filter { $0.accountId != FakeDataSeeder.AccountID.northwindGooglePlay }
                play.append(playEntry(clock: clock))
                try GooglePlayRevenueHookDirectory.shared.write(play)
            }
            let store = RevenueEventStore.shared
            if let url = store.fileURL {
                try? FileManager.default.removeItem(at: url)
            }
            try store.append(events(clock: clock, includesGooglePlay: includesGooglePlay), now: clock.now)
        } catch {
            Log.print.error("[FakeData] Revenue seed failed: \(error.localizedDescription)")
        }
    }

    private static func merging(_ entries: [AppStoreRevenueHookEntry], _ entry: AppStoreRevenueHookEntry) -> [AppStoreRevenueHookEntry] {
        entries.filter { $0.appKey != entry.appKey && $0.hookId != entry.hookId } + [entry]
    }

    static func appStoreEntry(clock: FakeClock) -> AppStoreRevenueHookEntry {
        AppStoreRevenueHookEntry(hookId: appStoreHookId, accountId: FakeDataSeeder.AccountID.northwindAppStore, appId: appStoreAppId,
                                 appName: FakeAppStoreConnectCatalog.trailhead.name, url: appStoreHookURL,
                                 enabledAt: clock.date(daysAgo: 45))
    }

    static func playEntry(clock: FakeClock) -> GooglePlayRevenueHookEntry {
        GooglePlayRevenueHookEntry(hookId: playHookId, accountId: FakeDataSeeder.AccountID.northwindGooglePlay,
                                   projectId: "northwind-play-console",
                                   subscriptionId: GooglePlayRevenueHookEntry.subscriptionId(hookId: playHookId),
                                   apps: [GooglePlayRevenueHookApp(packageName: playPackageName, name: FakeGooglePlayCatalog.trailhead.name)],
                                   categories: GooglePlayRevenueCategory.defaults.reduce(into: [String: Bool]()) { $0[$1.key.rawValue] = true },
                                   enabledAt: clock.date(daysAgo: 45), testReceived: true,
                                   lastTestAt: clock.date(daysAgo: 45).timeIntervalSince1970)
    }

    // MARK: - Events

    private struct Product {
        let id: String
        /// Milliunits by currency.
        let prices: [String: Int64]
    }

    private static let monthly = Product(id: "trailhead.pro.monthly",
                                         prices: ["EUR": 1990, "USD": 1990, "BRL": 9900, "JPY": 300_000])
    private static let yearly = Product(id: "trailhead.pro.yearly",
                                        prices: ["EUR": 9990, "USD": 9990, "BRL": 49_900, "JPY": 1_500_000])
    private static let lifetime = Product(id: "trailhead.lifetime",
                                          prices: ["EUR": 24_990, "USD": 24_990, "BRL": 129_900, "JPY": 3_800_000])

    /// Storefront (alpha-3) and its currency; most are euro storefronts, so
    /// the headline is in euros and a few rows show other currencies.
    private static let storefronts: [(String, String)] = [
        ("DEU", "EUR"), ("USA", "USD"), ("BRA", "BRL"), ("FRA", "EUR"),
        ("JPN", "JPY"), ("ESP", "EUR"), ("ITA", "EUR"), ("NLD", "EUR")
    ]

    /// Each kind once in the last two hours (Today's tiles all count),
    /// then a month of events (the prototype's mix).
    static func events(clock: FakeClock, includesGooglePlay: Bool) -> [RevenueEvent] {
        var all = storeEvents(provider: .appStore, clock: clock, seed: 7)
        if includesGooglePlay {
            all += storeEvents(provider: .googlePlay, clock: clock, seed: 11)
        }
        return all
    }

    private static func storeEvents(provider: RevenueEventProvider, clock: FakeClock, seed start: Int) -> [RevenueEvent] {
        var seed = start
        func random() -> Double {
            seed = (seed * 16_807) % 2_147_483_647
            return Double(seed - 1) / 2_147_483_646
        }
        var events: [RevenueEvent] = []
        let recent: [(Double, RevenueEventKind)] = [(3, .newSubscription), (17, .renewal), (41, .purchase), (66, .refund),
                                                    (95, .cancellation), (118, .billingProblem)]
        for (index, (minutesAgo, kind)) in recent.enumerated() {
            events.append(event(index: index, provider: provider, kind: kind, minutesAgo: minutesAgo, clock: clock,
                                random: random))
        }
        var minutesAgo = 140.0
        var index = recent.count
        while minutesAgo < 30 * 24 * 60 {
            let draw = random()
            let kind: RevenueEventKind = draw < 0.34 ? .newSubscription : draw < 0.62 ? .renewal : draw < 0.76 ? .purchase
                : draw < 0.83 ? .refund : draw < 0.94 ? .cancellation : .billingProblem
            events.append(event(index: index, provider: provider, kind: kind, minutesAgo: minutesAgo, clock: clock, random: random))
            index += 1
            minutesAgo += 20 + (random() * 120).rounded()
        }
        return events
    }

    private static func event(index: Int, provider: RevenueEventProvider, kind: RevenueEventKind, minutesAgo: Double,
                              clock: FakeClock, random: () -> Double) -> RevenueEvent {
        var product = kind == .purchase ? lifetime : (random() < 0.55 ? monthly : yearly)
        if kind == .refund, random() < 0.3 { product = lifetime }
        let date = clock.now.addingTimeInterval(-minutesAgo * 60)
        let serial = 2_000_000_800_000_000 + Int64(index) * 7_919
        switch provider {
        case .appStore:
            let (storefront, currency) = storefronts[Int(random() * Double(storefronts.count)) % storefronts.count]
            return RevenueEvent(id: "fake.appStore.\(index)", provider: .appStore,
                                accountId: FakeDataSeeder.AccountID.northwindAppStore, appId: appStoreAppId, kind: kind,
                                productId: product.id, price: product.prices[currency], currency: currency,
                                storefront: storefront, transactionId: String(serial), isSandbox: index == 9, date: date)
        case .googlePlay:
            let digits = String(serial)
            let orderId = "GPA.3389-\(digits.suffix(4))-\(digits.suffix(9).prefix(5))"
            return RevenueEvent(id: "fake.googlePlay.\(index)", provider: .googlePlay,
                                accountId: FakeDataSeeder.AccountID.northwindGooglePlay, appId: playPackageName, kind: kind,
                                productId: product.id, orderId: orderId, date: date)
        }
    }
}
#endif
