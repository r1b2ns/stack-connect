import Foundation

// MARK: - Storage

/// Whether the Authenticator intro sheet (four pages on how the codes work)
/// was seen on this install.
@MainActor
protocol AuthenticatorIntroStoring: AnyObject {
    var hasSeen: Bool { get }
    func markSeen()
}

/// `UserDefaults`, like `ProjectsIntroPreferences`. Not kept by Settings ›
/// "Delete All Accounts" (`AppPreferencesWipePolicy`): after a reset the
/// intro shows again, like the projects intro.
@MainActor
final class AuthenticatorIntroPreferences: AuthenticatorIntroStoring {
    static let seenKey = "authenticatorIntro.seen"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasSeen: Bool { defaults.bool(forKey: Self.seenKey) }

    func markSeen() {
        defaults.set(true, forKey: Self.seenKey)
    }
}

/// Unit tests, and the DEBUG fake data mode (nothing persisted).
@MainActor
final class InMemoryAuthenticatorIntroStore: AuthenticatorIntroStoring {
    private(set) var hasSeen: Bool

    init(hasSeen: Bool = false) {
        self.hasSeen = hasSeen
    }

    func markSeen() {
        hasSeen = true
    }
}

// MARK: - Factory

@MainActor
enum AuthenticatorIntroStoreFactory {

    /// The live store, or in the DEBUG fake data mode one in memory for the
    /// whole launch: already seen (UI tests that open the Authenticator tab
    /// are never blocked by the sheet) unless
    /// `-StackFakeAuthenticatorIntro YES`, which shows it on the first visit
    /// of each launch.
    static func make() -> AuthenticatorIntroStoring {
        #if DEBUG
        if FakeDataMode.current.isEnabled {
            return fakeStore
        }
        #endif
        return AuthenticatorIntroPreferences()
    }

    #if DEBUG
    static let fakeArgumentKey = "StackFakeAuthenticatorIntro"

    /// One per launch, so leaving the tab and coming back doesn't show the
    /// intro again.
    private static let fakeStore = InMemoryAuthenticatorIntroStore(
        hasSeen: !forcesIntro(arguments: ProcessInfo.processInfo.arguments)
    )

    /// `-StackFakeAuthenticatorIntro YES` (also `true` / `1`); the last
    /// occurrence wins.
    static func forcesIntro(arguments: [String]) -> Bool {
        StackIntroLaunchArgument.isOn(fakeArgumentKey, in: arguments)
    }
    #endif
}
