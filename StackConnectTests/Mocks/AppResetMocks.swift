import Foundation
@testable import StackConnect

/// Records the reset's device effects instead of touching the device.
@MainActor
final class MockAppResetSystemEffects: AppResetSystemEffects {
    private(set) var calls: [String] = []

    func endLiveActivities() async { calls.append("endLiveActivities") }
    func clearNotifications() async { calls.append("clearNotifications") }
    func clearSpotlight() async { calls.append("clearSpotlight") }
    func clearNetworkAudit() async { calls.append("clearNetworkAudit") }
    func clearURLCache() { calls.append("clearURLCache") }
    func reloadWidgets() { calls.append("reloadWidgets") }
    func appLockSettingDidChange() { calls.append("appLockSettingDidChange") }
    func refreshPushObservers() { calls.append("refreshPushObservers") }
    func markFakeDataReset() { calls.append("markFakeDataReset") }
}

/// Counts the "start the UI over" requests.
@MainActor
final class MockAppSession: AppSessionResetting {
    private(set) var resetCount = 0

    func didResetAppData() {
        resetCount += 1
    }
}

/// A reset that only records it ran (or fails).
@MainActor
final class MockAppDataResetter: AppDataResetting {
    struct InjectedFailure: Error {}

    var result = AppDataReset(accountCount: 0, failedAccountCount: 0)
    var fails = false
    /// Replayed to `progress` before returning.
    var events: [AppResetProgressEvent] = []
    /// Runs before returning (to see the state while the reset runs).
    var onReset: (@MainActor () async -> Void)?
    private(set) var resetCount = 0

    func resetAll(progress: AppResetProgressHandler?) async throws -> AppDataReset {
        resetCount += 1
        for event in events {
            progress?(event)
        }
        await onReset?()
        if fails { throw InjectedFailure() }
        return result
    }
}
