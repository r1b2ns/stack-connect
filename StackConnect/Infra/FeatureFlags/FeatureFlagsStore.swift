import Combine
import Foundation

extension Notification.Name {
    /// Posted (on the main thread) by `FeatureFlagsStore` after the remote
    /// feature flag values changed. For consumers that don't hold a Combine
    /// subscription; screens observe the store or its `changes` instead.
    static let featureFlagsDidChange = Notification.Name("featureFlagsDidChange")
}

/// The observable side of the remote feature flags: holds the remote values
/// currently applied and tells the app when they change, so every remote
/// flag (`FeatureFlag.remoteConfigKey`) takes effect in the running app
/// without a relaunch.
///
/// - `FeatureFlags.isEnabled` keeps being the single way to READ a flag; the
///   store only publishes the remote snapshot into `FeatureFlags.remoteValues`
///   (same precedence: stored value / launch argument > remote > session
///   default > compiled-in default).
/// - Views that read a flag in `body` observe the store (`revision`), so
///   SwiftUI redraws them.
/// - View models and coordinators that cache a flag subscribe to `changes`
///   and recompute.
/// - Anything else can listen to `Notification.Name.featureFlagsDidChange`.
///
/// Fed by `RemoteFeatureFlagsBootstrap` (launch, real-time Remote Config
/// updates, return to the foreground). Publishes only when the snapshot
/// actually changes.
@MainActor
final class FeatureFlagsStore: ObservableObject {

    static let shared = FeatureFlagsStore()

    /// Bumped on every applied change: observe it to redraw on a flag flip.
    @Published private(set) var revision = 0

    /// The remote snapshot currently applied, `nil` until the first `apply`.
    private(set) var remoteValues: RemoteFeatureValueSnapshot?

    /// Emits (on the main actor) after each applied change, once the new
    /// values are readable through `FeatureFlags`.
    var changes: AnyPublisher<Void, Never> {
        changesSubject.eraseToAnyPublisher()
    }

    private let changesSubject = PassthroughSubject<Void, Never>()
    private let notificationCenter: NotificationCenter
    private let publishRemoteValues: (RemoteFeatureValueSnapshot) -> Void

    /// - Parameters:
    ///   - publishRemoteValues: where an applied snapshot goes; the app-wide
    ///     `FeatureFlags.remoteValues` by default. Injected in tests so they
    ///     never touch the shared flags.
    init(
        notificationCenter: NotificationCenter = .default,
        publishRemoteValues: @escaping (RemoteFeatureValueSnapshot) -> Void = { FeatureFlags.remoteValues = $0 }
    ) {
        self.notificationCenter = notificationCenter
        self.publishRemoteValues = publishRemoteValues
    }

    /// Applies `snapshot` (the values Remote Config activated). Returns
    /// `false`, and publishes nothing, when it equals the one applied.
    @discardableResult
    func apply(_ snapshot: RemoteFeatureValueSnapshot) -> Bool {
        guard snapshot != remoteValues else { return false }
        remoteValues = snapshot
        publishRemoteValues(snapshot)
        revision += 1
        changesSubject.send()
        notificationCenter.post(name: .featureFlagsDidChange, object: self)
        Log.print.info("[FeatureFlags] Remote flags applied (revision \(self.revision)): \(snapshot.values.count) value(s)")
        return true
    }
}
