import Foundation

// MARK: - Protocols

/// The revenue alerts this device received for one app.
protocol RevenueEventReading: Sendable {
    /// Newest first.
    func events(for target: RevenueTarget) async -> [RevenueEvent]
}

/// Whether revenue alerts are on: per app on the App Store (its revenue
/// hook, `AppStoreRevenueHookDirectory`), per account on Google Play (the
/// account's hook, `GooglePlayRevenueHookDirectory`). The same directories
/// Settings › Push writes when alerts are turned on, and the Notification
/// Service Extension reads to name an alert's app.
protocol RevenueAlertStatusReading: Sendable {
    func alertsAreOn(for target: RevenueTarget) async -> Bool
}

// MARK: - Implementation

/// Reads the App Group files: no request, no new API call.
struct RevenueService: RevenueEventReading, RevenueAlertStatusReading {

    private let injectedEvents: RevenueEventStore?
    private let injectedAppStoreHooks: AppStoreRevenueHookDirectory?
    private let injectedPlayHooks: GooglePlayRevenueHookDirectory?

    init(events: RevenueEventStore? = nil, appStoreHooks: AppStoreRevenueHookDirectory? = nil,
         playHooks: GooglePlayRevenueHookDirectory? = nil) {
        injectedEvents = events
        injectedAppStoreHooks = appStoreHooks
        injectedPlayHooks = playHooks
    }

    // Read late: the DEBUG fake data mode moves the directory at launch.
    private var eventStore: RevenueEventStore { injectedEvents ?? .shared }
    private var appStoreHooks: AppStoreRevenueHookDirectory { injectedAppStoreHooks ?? .shared }
    private var playHooks: GooglePlayRevenueHookDirectory { injectedPlayHooks ?? .shared }

    func events(for target: RevenueTarget) async -> [RevenueEvent] {
        eventStore.events(provider: target.provider, accountId: target.account.id, appId: target.appId)
    }

    func alertsAreOn(for target: RevenueTarget) async -> Bool {
        switch target.provider {
        case .appStore:
            return appStoreHooks.allEntries().contains { $0.accountId == target.account.id && $0.appId == target.appId }
        case .googlePlay:
            return playHooks.allEntries().contains { $0.accountId == target.account.id }
        }
    }
}

// MARK: - Availability

/// Whether an app's detail shows the Revenue row: revenue alerts are part
/// of push (flag `ciLiveActivity`, the gate of Settings › Push). An App
/// Store Connect account added with an Apple ID only gets it while
/// `appleIdSignIn` is ON (its screen is the "Needs an API key" gate, an
/// Apple ID entry point).
enum RevenueAvailability {
    static func isAvailable(for account: AccountModel, featureFlags: FeatureFlags) -> Bool {
        guard featureFlags.isEnabled(.ciLiveActivity) else { return false }
        if account.isAppleIdSession { return featureFlags.isEnabled(.appleIdSignIn) }
        return true
    }
}
