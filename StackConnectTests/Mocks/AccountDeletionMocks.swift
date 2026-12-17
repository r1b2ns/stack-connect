import Foundation
import StackProtocols
@testable import StackConnect

/// Records the account deletion screen's device effects.
@MainActor
final class MockAccountDeletionSystem: AccountDeletionSystemControlling {
    private(set) var calls: [String] = []
    private(set) var announcements: [String] = []
    private(set) var isIdleTimerDisabled = false
    private(set) var isBackgroundWorkRunning = false

    func setIdleTimerDisabled(_ disabled: Bool) {
        calls.append("idleTimer(\(disabled))")
        isIdleTimerDisabled = disabled
    }

    func beginBackgroundWork() {
        calls.append("beginBackgroundWork")
        isBackgroundWorkRunning = true
    }

    func endBackgroundWork() {
        calls.append("endBackgroundWork")
        isBackgroundWorkRunning = false
    }

    func announce(_ message: String) {
        announcements.append(message)
    }
}

/// A test clock: `now` advances only when told to (or by `sleep`).
@MainActor
final class MockDeletionClock {
    var current = Date(timeIntervalSince1970: 1_000_000)
    private(set) var sleeps: [TimeInterval] = []

    func advance(_ seconds: TimeInterval) {
        current = current.addingTimeInterval(seconds)
    }

    func sleep(_ seconds: TimeInterval) {
        sleeps.append(seconds)
        current = current.addingTimeInterval(seconds)
    }
}

/// A presenter already busy with another deletion: every call is ignored
/// (never runs the cascade or the reset).
@MainActor
final class BusyAccountDeletionPresenter: AccountDeletionPresenting {
    private(set) var deleteCalls = 0
    private(set) var resetCalls = 0

    func deleteAccount(_ account: AccountModel, cascade: @escaping AccountDeletionCascade) async -> AccountDeletionReport {
        deleteCalls += 1
        return .ignored
    }

    func resetAllAccounts(using resetter: AppDataResetting, afterReset: @escaping @MainActor () async -> Void) async -> AppResetReport {
        resetCalls += 1
        return .ignored
    }
}

@MainActor
enum AccountDeletionTestSupport {

    /// A session over mocks. No minimum display time unless asked.
    static func makeSession(
        analytics: AnalyticsTracking = MockAnalyticsTracker(),
        system: MockAccountDeletionSystem = MockAccountDeletionSystem(),
        clock: MockDeletionClock? = nil,
        minimumDisplay: TimeInterval = 0
    ) -> AccountDeletionSession {
        let clock = clock ?? MockDeletionClock()
        return AccountDeletionSession(
            analytics: analytics,
            system: system,
            now: { clock.current },
            sleep: { await clock.sleep($0) },
            minimumDisplay: minimumDisplay
        )
    }

    /// Taps "Close" as soon as `session` shows a failure (a failed deletion
    /// waits for the user). Cancel the task when done.
    static func closeOnFailure(_ session: AccountDeletionSession) -> Task<Void, Never> {
        Task { @MainActor in
            while !Task.isCancelled {
                if session.uiState.showsTryAgain {
                    session.close()
                    return
                }
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
    }

    /// Waits (bounded) until `condition` holds.
    static func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
}
