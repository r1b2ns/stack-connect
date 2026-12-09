import Combine
import Foundation
import UIKit

// MARK: - Locking

/// The app-wide lock (Settings › Security › Require Face ID): the whole app,
/// on every layout (tab bar, split view, sheets, full-screen covers), sits
/// behind it while it is locked. See `AppLockSceneCover` for the window that
/// covers the content.
@MainActor
protocol AppLocking: AnyObject {
    /// "Require Face ID" is on.
    var isEnabled: Bool { get }
    var isLocked: Bool { get }
    /// Emits the current value, then every change.
    var lockStatePublisher: AnyPublisher<Bool, Never> { get }
    /// What the device unlocks with (titles and icons).
    var biometry: AppLockBiometry { get }
    /// Asks for Face ID / the passcode; unlocks on success. Never runs two
    /// prompts at once.
    @discardableResult
    func unlock() async -> Bool
    /// The automatic prompt of the lock screen: at most once per lock, so a
    /// cancelled prompt never comes back on its own (the Unlock button stays).
    func unlockAutomaticallyIfNeeded() async
    /// "Require Face ID" was turned on or off.
    func settingDidChange()
}

/// Locks the app while "Require Face ID" is on: at launch, and again after
/// the app spent at least "Lock after" in the background.
@MainActor
final class AppLockController: ObservableObject, AppLocking {

    /// Built at launch (`StackConnectApp.init`) once the preferences store is
    /// ready (the fake data mode swaps it first).
    static let shared: AppLockController = {
        let preferences = AppLockPreferences()
        let options = AppLockLaunchOptions.current
        options.applyToPreferences(preferences)
        return AppLockController(
            preferences: preferences,
            authenticator: options.authenticator,
            promptsAutomatically: options.promptsAutomatically
        )
    }()

    @Published private(set) var isLocked: Bool {
        didSet {
            // A new lock gets its own automatic prompt.
            if isLocked, !oldValue { didPromptAutomatically = false }
            lockState.send(isLocked)
        }
    }

    /// Sent from `didSet`, not `$isLocked`: `@Published` emits in `willSet`,
    /// so a subscriber reading `isLocked` (or `isEnabled`-based state) there
    /// would still see the old value.
    private let lockState: CurrentValueSubject<Bool, Never>

    var lockStatePublisher: AnyPublisher<Bool, Never> {
        lockState.removeDuplicates().eraseToAnyPublisher()
    }

    var isEnabled: Bool { preferences.isEnabled }

    var biometry: AppLockBiometry { authenticator.biometry }

    /// The authenticator the Settings toggle confirms with (the UI tests'
    /// fake while they run).
    let authenticator: DeviceOwnerAuthenticating

    private let preferences: AppLockPreferences
    private let promptsAutomatically: Bool
    private let now: () -> Date
    private var backgroundedAt: Date?
    private var isAuthenticating = false
    private var didPromptAutomatically = false
    private var cancellables = Set<AnyCancellable>()

    init(
        preferences: AppLockPreferences = AppLockPreferences(),
        authenticator: DeviceOwnerAuthenticating = LocalDeviceOwnerAuthenticator(),
        promptsAutomatically: Bool = true,
        notificationCenter: NotificationCenter = .default,
        now: @escaping () -> Date = Date.init
    ) {
        preferences.migrateAuthenticatorLockIfNeeded()
        self.preferences = preferences
        self.authenticator = authenticator
        self.promptsAutomatically = promptsAutomatically
        self.now = now
        self.isLocked = preferences.isEnabled
        self.lockState = CurrentValueSubject(preferences.isEnabled)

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

        if isLocked { Log.print.info("[AppLock] Locked at launch") }
    }

    func appDidEnterBackground() {
        backgroundedAt = now()
        if preferences.isEnabled, preferences.interval == .immediately {
            isLocked = true
        }
    }

    func appWillEnterForeground() {
        defer { backgroundedAt = nil }
        guard preferences.isEnabled, let backgroundedAt else { return }
        if now().timeIntervalSince(backgroundedAt) >= preferences.interval.seconds {
            isLocked = true
        }
    }

    @discardableResult
    func unlock() async -> Bool {
        guard isLocked else { return true }
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let reason = String(localized: "Unlock StackConnect.", comment: "App lock: Face ID / passcode prompt reason.")
        let succeeded = await authenticator.authenticate(reason: reason)
        if succeeded {
            isLocked = false
            Log.print.info("[AppLock] Unlocked")
        }
        return succeeded
    }

    func unlockAutomaticallyIfNeeded() async {
        guard promptsAutomatically, isLocked, !didPromptAutomatically, !isAuthenticating else { return }
        didPromptAutomatically = true
        await unlock()
    }

    func settingDidChange() {
        // Turning it on happens right after a successful authentication
        // (Settings asks first): stay unlocked until the next background.
        if !preferences.isEnabled {
            isLocked = false
        }
    }
}
