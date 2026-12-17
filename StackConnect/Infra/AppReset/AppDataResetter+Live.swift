import ActivityKit
import CoreSpotlight
import Foundation
import UserNotifications
import WidgetKit

extension AppDataResetter {

    /// The reset over the app's real stores, or — in the DEBUG fake data
    /// mode — over its fakes only: the fake store, keys, Authenticator and
    /// preferences suite. The developer's real Keychain, preferences,
    /// Spotlight index and audit log are never touched from fake data.
    static func live(storage: PersistentStorable, keychain: KeyStorable) -> AppDataResetter {
        #if DEBUG
        let isFakeDataMode = FakeDataMode.current.isEnabled
        #else
        let isFakeDataMode = false
        #endif
        return AppDataResetter(
            storage: storage,
            keychain: keychain,
            authenticator: AuthenticatorStore.shared,
            preferences: preferenceDomains(isFakeDataMode: isFakeDataMode),
            files: { removableFiles(isFakeDataMode: isFakeDataMode) },
            relay: BackendEnvironment.pushRelay,
            system: LiveAppResetSystemEffects(isFakeDataMode: isFakeDataMode)
        )
    }

    /// The standard defaults and the App Group's (the widget extension's
    /// mirror), or the fake data mode's own suite.
    static func preferenceDomains(isFakeDataMode: Bool) -> [AppPreferencesDomain] {
        #if DEBUG
        if isFakeDataMode {
            let suite = FakeDataBootstrap.defaultsSuiteName
            return [AppPreferencesDomain(defaults: UserDefaultsStorable.sharedDefaults, name: suite)]
        }
        #endif
        var domains: [AppPreferencesDomain] = []
        if let bundleId = Bundle.main.bundleIdentifier {
            domains.append(AppPreferencesDomain(defaults: .standard, name: bundleId))
        }
        if let group = UserDefaults(suiteName: AppGroup.identifier) {
            domains.append(AppPreferencesDomain(defaults: group, name: AppGroup.identifier))
        }
        return domains
    }

    /// Files written outside SwiftData. In fake data mode the widget and
    /// hook stores already point at the fake directory.
    static func removableFiles(isFakeDataMode: Bool) -> [URL] {
        var urls: [URL] = [
            WidgetDashboardSnapshotStore.fileURL(),
            FirebaseAnalyticsWidgetSnapshotStore.fileURL(),
            WidgetIconCache.directory(),
            AppStoreHookDirectory.defaultFileURL,
            AppStoreRevenueHookDirectory.defaultFileURL,
            GooglePlayRevenueHookDirectory.defaultFileURL,
            RevenueEventStore.defaultFileURL
        ].compactMap { $0 }
        guard !isFakeDataMode else { return urls }
        urls.append(AnalyticsReportFileStore.baseDirectory())
        // Exports (CSV, certificates, archives) left in the temporary directory.
        let temporary = FileManager.default.temporaryDirectory
        urls += (try? FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? []
        return urls
    }
}

/// The real device effects of the reset.
@MainActor
final class LiveAppResetSystemEffects: AppResetSystemEffects {

    private let isFakeDataMode: Bool

    init(isFakeDataMode: Bool) {
        self.isFakeDataMode = isFakeDataMode
    }

    func endLiveActivities() async {
        let runs = await ActivityKitTokenSource<CIRunActivityAttributes>().endAllImmediately()
        let reviews = await ActivityKitTokenSource<AppReviewActivityAttributes>.appReview().endAllImmediately()
        Log.print.info("[AppReset] Ended \(runs + reviews) Live Activities")
    }

    func clearNotifications() async {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        try? await center.setBadgeCount(0)
    }

    func clearSpotlight() async {
        guard !isFakeDataMode else { return }
        do {
            try await CoreSpotlightIndexWriter().replaceAll(with: [])
        } catch {
            Log.print.error("[AppReset] Spotlight not cleared: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clearNetworkAudit() async {
        guard !isFakeDataMode else { return }
        await FileNetworkAuditStore.shared.deleteAll()
    }

    func clearURLCache() {
        guard !isFakeDataMode else { return }
        URLCache.shared.removeAllCachedResponses()
    }

    func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    func appLockSettingDidChange() {
        AppLockController.shared.settingDidChange()
    }

    func refreshPushObservers() {
        Task { @MainActor in
            await LiveActivityTokenObserver.shared.refresh()
            await LiveActivityTokenObserver.appReview.refresh()
            await PushAlertTokenController.shared.refresh()
        }
    }

    func markFakeDataReset() {
        #if DEBUG
        if isFakeDataMode {
            FakeDataBootstrap.markFactoryReset()
        }
        #endif
    }
}
