import Combine
import UIKit

/// Holds work a screen starts on appearance (e.g. Home's foreground sync)
/// while the app is in the background.
///
/// A silent push cold launch still builds the SwiftUI scene in the
/// background, so the root views' `.task`/`onAppear` run there: their
/// foreground (full, unbounded) sync would take the push's place and its
/// deadline. Deferred work runs once, when the app becomes active.
@MainActor
protocol ForegroundWorkGating: AnyObject {
    /// Runs `work` now unless the app is in the background; then once, when
    /// the app becomes active. A call while work is deferred replaces it
    /// (still one run). Returns `true` when `work` ran now.
    @discardableResult
    func runInForeground(_ label: String, _ work: @escaping @MainActor () -> Void) -> Bool
}

/// `UIApplication`-backed `ForegroundWorkGating`. `.inactive` (a foreground
/// launch still connecting its scene) counts as foreground: only
/// `.background` defers.
@MainActor
final class ForegroundWorkGate: ForegroundWorkGating {

    private let isInBackground: @MainActor () -> Bool
    private let notificationCenter: NotificationCenter
    private var pending: (label: String, work: @MainActor () -> Void)?
    private var observer: AnyCancellable?

    init(isInBackground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .background },
         notificationCenter: NotificationCenter = .default) {
        self.isInBackground = isInBackground
        self.notificationCenter = notificationCenter
    }

    /// Whether work waits for the app to become active.
    var hasPendingWork: Bool { pending != nil }

    @discardableResult
    func runInForeground(_ label: String, _ work: @escaping @MainActor () -> Void) -> Bool {
        guard isInBackground() else {
            work()
            return true
        }
        Log.print.notice("[ForegroundGate] \(label, privacy: .public) deferred: the app is in the background; it runs once the app becomes active")
        pending = (label, work)
        if observer == nil {
            // UIKit posts it on the main thread.
            observer = notificationCenter.publisher(for: UIApplication.didBecomeActiveNotification)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.runPending() }
                }
        }
        return false
    }

    private func runPending() {
        observer = nil
        guard let pending else { return }
        self.pending = nil
        Log.print.notice("[ForegroundGate] \(pending.label, privacy: .public) runs now: the app became active")
        pending.work()
    }
}
