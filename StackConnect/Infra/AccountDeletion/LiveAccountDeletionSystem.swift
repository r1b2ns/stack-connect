import UIKit

/// The real device effects of a running account deletion.
@MainActor
final class LiveAccountDeletionSystem: AccountDeletionSystemControlling {

    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// What the idle timer was before the deletion turned it off.
    private var previousIdleTimerDisabled: Bool?

    func setIdleTimerDisabled(_ disabled: Bool) {
        let application = UIApplication.shared
        if disabled {
            if previousIdleTimerDisabled == nil {
                previousIdleTimerDisabled = application.isIdleTimerDisabled
            }
            application.isIdleTimerDisabled = true
        } else {
            application.isIdleTimerDisabled = previousIdleTimerDisabled ?? false
            previousIdleTimerDisabled = nil
        }
    }

    func beginBackgroundWork() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AccountDeletion") { [weak self] in
            // Expiration: the system calls it on the main thread.
            MainActor.assumeIsolated {
                Log.print.notice("[AccountDeletion] Background time expired before the deletion finished")
                self?.endBackgroundWork()
            }
        }
    }

    func endBackgroundWork() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func announce(_ message: String) {
        guard UIAccessibility.isVoiceOverRunning, !message.isEmpty else { return }
        UIAccessibility.post(notification: .announcement, argument: message)
    }
}
