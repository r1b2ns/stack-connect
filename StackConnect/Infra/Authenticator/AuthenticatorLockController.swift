import Combine
import Foundation
import LocalAuthentication
import UIKit

// MARK: - Owner authentication

/// Confirms the device owner (Face ID / Touch ID, or the passcode as a
/// fallback) before codes are shown.
protocol AuthenticatorOwnerAuthenticating: Sendable {
    func authenticate(reason: String) async -> Bool
}

struct LocalAuthenticatorOwnerAuthenticator: AuthenticatorOwnerAuthenticating {

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        // `.deviceOwnerAuthentication` falls back to the passcode when
        // biometrics are unavailable or fail.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Log.print.warning("[Authenticator] Owner authentication unavailable: \(error?.localizedDescription ?? "", privacy: .public)")
            return false
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            Log.print.info("[Authenticator] Owner authentication declined")
            return false
        }
    }
}

// MARK: - Locking

/// The lock state of the Authenticator, shared by every screen that shows
/// codes (list, detail; tab bar and split view alike).
@MainActor
protocol AuthenticatorLocking: AnyObject {
    var isLocked: Bool { get }
    /// Emits the current value, then every change.
    var lockStatePublisher: AnyPublisher<Bool, Never> { get }
    /// Asks for Face ID / the passcode; unlocks on success.
    @discardableResult
    func unlock() async -> Bool
    /// "Require Face ID" was turned on or off.
    func requireFaceIDDidChange()
}

/// Locks the codes while "Require Face ID" is on: at launch, and again after
/// the app spent at least "Lock after" in the background.
@MainActor
final class AuthenticatorLockController: AuthenticatorLocking {

    static let shared = AuthenticatorLockController()

    @Published private(set) var isLocked: Bool

    var lockStatePublisher: AnyPublisher<Bool, Never> {
        $isLocked.removeDuplicates().eraseToAnyPublisher()
    }

    private let preferences: AuthenticatorPreferences
    private let authenticator: AuthenticatorOwnerAuthenticating
    private let now: () -> Date
    private var backgroundedAt: Date?
    private var cancellables = Set<AnyCancellable>()

    init(
        preferences: AuthenticatorPreferences = AuthenticatorPreferences(),
        authenticator: AuthenticatorOwnerAuthenticating = LocalAuthenticatorOwnerAuthenticator(),
        notificationCenter: NotificationCenter = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.preferences = preferences
        self.authenticator = authenticator
        self.now = now
        self.isLocked = preferences.requireFaceID

        notificationCenter.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.appDidEnterBackground() }
            }
            .store(in: &cancellables)
        notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.appWillEnterForeground() }
            }
            .store(in: &cancellables)
    }

    func appDidEnterBackground() {
        backgroundedAt = now()
        if preferences.requireFaceID, preferences.lockInterval == .immediately {
            isLocked = true
        }
    }

    func appWillEnterForeground() {
        defer { backgroundedAt = nil }
        guard preferences.requireFaceID, let backgroundedAt else { return }
        if now().timeIntervalSince(backgroundedAt) >= preferences.lockInterval.seconds {
            isLocked = true
        }
    }

    @discardableResult
    func unlock() async -> Bool {
        guard isLocked else { return true }
        let reason = String(localized: "Unlock your two-factor codes.", comment: "Authenticator: Face ID / passcode prompt reason.")
        let succeeded = await authenticator.authenticate(reason: reason)
        if succeeded {
            isLocked = false
            Log.print.info("[Authenticator] Unlocked")
        }
        return succeeded
    }

    func requireFaceIDDidChange() {
        // Turning it on happens right after a successful authentication
        // (Settings asks first): stay unlocked until the next background.
        if !preferences.requireFaceID {
            isLocked = false
        }
    }
}
