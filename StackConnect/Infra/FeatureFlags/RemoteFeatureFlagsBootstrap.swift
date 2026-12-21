import FirebaseRemoteConfig
import Foundation
import UIKit

/// The activated remote flag values: a plain dictionary, so readers never
/// touch Firebase. Replaced as a whole whenever Remote Config activates new
/// values (`FeatureFlagsStore.apply`, which compares snapshots).
struct RemoteFeatureValueSnapshot: RemoteFeatureValueProviding, Equatable {
    let values: [String: Bool]

    func boolValue(forKey key: String) -> Bool? {
        values[key]
    }
}

/// Wires the remote feature flags (`FeatureFlag.remoteConfigKey`) to Firebase
/// Remote Config at app start, and keeps them live for the whole session.
///
/// - Launch: the values ACTIVATED by an earlier launch are applied before any
///   screen exists (`FeatureFlagsStore.apply`), so the first frame already
///   uses them. Then a fetch + activate runs; what it brings applies right
///   away.
/// - Real time: a Remote Config update listener activates and applies every
///   change published in the Firebase console while the app runs.
/// - Return to the foreground: another fetch + activate (throttled by
///   `minimumFetchInterval`), the fallback for updates missed while the
///   real-time connection was down (backgrounded app, no network).
///
/// Every applied change goes through `FeatureFlagsStore`, which publishes it
/// only when the snapshot actually changed; screens observing the store (or
/// its `changes`) update in place.
///
/// Remote Config is configuration, not tracking: it runs whatever the
/// analytics opt-out says and never turns Analytics collection on (that stays
/// `AnalyticsService`'s job). Without Firebase (no `GoogleService-Info.plist`,
/// unit-test host, fake data mode) nothing is installed and every flag keeps
/// its session default or compiled-in default (`FeatureFlag.defaultValue`).
///
/// Every flag has a `remoteConfigKey` (project rule), so every flag is read
/// here. Flags read before this runs (`networkAudit`'s capture, installed in
/// `StackConnectApp.init` ahead of Firebase) only see the remote value at
/// their later reads.
@MainActor
enum RemoteFeatureFlagsBootstrap {

    /// 0 in Debug (iterate on the console freely), 1 hour in Release.
    static var minimumFetchInterval: TimeInterval {
        #if DEBUG
        return 0
        #else
        return 3600
        #endif
    }

    /// The real-time listener, kept for the app's life.
    private static var configUpdateListener: ConfigUpdateListenerRegistration?
    /// The return-to-foreground observer, kept for the app's life.
    private static var foregroundObserver: NSObjectProtocol?

    /// - Parameter firebaseConfigured: whether `FirebaseApp.configure()` ran
    ///   (`AnalyticsBootstrap.didConfigureFirebase`).
    static func install(firebaseConfigured: Bool, store: FeatureFlagsStore = .shared) {
        guard firebaseConfigured else {
            Log.print.info("[FeatureFlags] Firebase not configured: remote flags use their defaults")
            return
        }
        let remoteConfig = RemoteConfig.remoteConfig()
        let settings = RemoteConfigSettings()
        settings.minimumFetchInterval = minimumFetchInterval
        remoteConfig.configSettings = settings

        store.apply(snapshot(of: remoteConfig))
        Log.print.info("[FeatureFlags] Remote flags applied at launch")

        fetchAndActivate(reason: "launch", store: store)
        listenForRealtimeUpdates(of: remoteConfig, store: store)

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                fetchAndActivate(reason: "foreground", store: store)
            }
        }
    }

    /// Fetches (respecting `minimumFetchInterval`), activates and applies.
    private static func fetchAndActivate(reason: String, store: FeatureFlagsStore) {
        RemoteConfig.remoteConfig().fetchAndActivate { status, error in
            if let error {
                Log.print.error("[FeatureFlags] Remote Config fetch failed (\(reason), current values kept): \(error.localizedDescription)")
                return
            }
            let statusRaw = status.rawValue
            Task { @MainActor in
                Log.print.info("[FeatureFlags] Remote Config fetched (\(reason), status \(statusRaw))")
                applyActivatedValues(store: store)
            }
        }
    }

    /// Real-time Remote Config: activates and applies each published update.
    private static func listenForRealtimeUpdates(of remoteConfig: RemoteConfig, store: FeatureFlagsStore) {
        configUpdateListener = remoteConfig.addOnConfigUpdateListener { update, error in
            if let error {
                Log.print.error("[FeatureFlags] Remote Config real-time update failed: \(error.localizedDescription)")
                return
            }
            let keys = update?.updatedKeys.sorted().joined(separator: ", ") ?? ""
            RemoteConfig.remoteConfig().activate { _, error in
                if let error {
                    Log.print.error("[FeatureFlags] Remote Config activation failed (real time): \(error.localizedDescription)")
                    return
                }
                Task { @MainActor in
                    Log.print.info("[FeatureFlags] Remote Config updated in real time: \(keys)")
                    applyActivatedValues(store: store)
                }
            }
        }
    }

    private static func applyActivatedValues(store: FeatureFlagsStore) {
        store.apply(snapshot(of: RemoteConfig.remoteConfig()))
    }

    /// The activated remote value of every flag with a `remoteConfigKey`. A
    /// parameter the activated config doesn't hold (default / static source)
    /// is left out, so the flag falls back to its default.
    private static func snapshot(of remoteConfig: RemoteConfig) -> RemoteFeatureValueSnapshot {
        var values: [String: Bool] = [:]
        for flag in FeatureFlag.allCases {
            guard let key = flag.remoteConfigKey else { continue }
            let value = remoteConfig.configValue(forKey: key)
            guard value.source == .remote else { continue }
            values[key] = value.boolValue
        }
        return RemoteFeatureValueSnapshot(values: values)
    }
}
