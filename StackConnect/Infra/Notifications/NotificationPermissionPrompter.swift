import Combine
import Foundation
import UserNotifications

/// Decides *when* the notification permission prompt is shown: only once the
/// user has at least one account, and only while the permission is still
/// `.notDetermined`. A user with zero accounts is never prompted.
///
/// The one trigger, so no account flow has to call it: evaluated once at
/// launch (`start()`, after the SwiftData store is ready — this covers
/// existing users who have accounts but were never asked) and again on every
/// `accountsDidChange`, which every create path posts (API key, Apple ID
/// sign-in, Google / Firebase, `.scexport` import).
///
/// Timing: each evaluation waits `promptDelay` first. A new account is saved
/// while the wizard animates to its done step; the short wait lets that
/// transition settle, so the system alert lands over the static "connected"
/// screen — the moment the value of status / review alerts is clearest —
/// instead of colliding with the animation. The wait also coalesces bursts
/// (a multi-account import posts once per save): only the latest evaluation
/// runs, and it reads the final state.
///
/// The prompt itself goes through `NotificationPermissionRequesting`
/// (`NotificationPermissionService`), which tracks
/// `request_notification_permission` and `notifications_enabled`.
@MainActor
final class NotificationPermissionPrompter {

    /// Built on first access, after `StackConnectApp` installed
    /// `SwiftDataStorable.shared`.
    static let shared = NotificationPermissionPrompter()

    /// Long enough for the wizard's step transition, short enough that the
    /// prompt still reads as part of "account connected".
    static let promptDelay: Duration = .seconds(1)

    private let storage: PersistentStorable
    private let authorization: NotificationAuthorizationCenter
    private let permission: NotificationPermissionRequesting
    private let notificationCenter: NotificationCenter
    private let delay: Duration
    private var subscription: AnyCancellable?
    /// Set when the prompt was requested in this process, so overlapping
    /// evaluations never ask twice. Across launches the system status
    /// (no longer `.notDetermined`) is the guard.
    private var hasRequested = false

    /// The evaluation started by the last `start()` / account change. Exposed
    /// so tests can await it deterministically.
    private(set) var pendingEvaluation: Task<Void, Never>?

    init(
        storage: PersistentStorable? = nil,
        authorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        permission: NotificationPermissionRequesting? = nil,
        notificationCenter: NotificationCenter = .default,
        delay: Duration = NotificationPermissionPrompter.promptDelay
    ) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.authorization = authorization
        self.permission = permission ?? NotificationPermissionService.shared
        self.notificationCenter = notificationCenter
        self.delay = delay
    }

    /// Evaluates now and on every later account change. Calling it again is
    /// a no-op for the observation.
    func start() {
        if subscription == nil {
            subscription = notificationCenter.publisher(for: .accountsDidChange)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.scheduleEvaluation() }
                }
        }
        scheduleEvaluation()
    }

    /// Asks for permission when the user has ≥1 account and hasn't answered
    /// the prompt yet. Returns whether the prompt was requested.
    @discardableResult
    func evaluate() async -> Bool {
        guard !hasRequested else { return false }
        guard await authorization.authorizationStatus() == .notDetermined else { return false }

        let accountCount: Int
        do {
            accountCount = try await storage.fetchAll(AccountModel.self).count
        } catch {
            Log.print.error("[Notifications] Accounts unreadable, permission prompt skipped: \(error.localizedDescription)")
            return false
        }
        // A newer evaluation superseded this one, or another one asked already.
        guard accountCount > 0, !Task.isCancelled, !hasRequested else { return false }

        hasRequested = true
        Log.print.info("[Notifications] Requesting permission after an account was connected")
        await permission.requestAuthorization(options: [.alert, .sound, .badge])
        return true
    }

    // MARK: - Private

    private func scheduleEvaluation() {
        pendingEvaluation?.cancel()
        let delay = delay
        pendingEvaluation = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.evaluate()
        }
    }
}
