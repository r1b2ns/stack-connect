import Foundation

// MARK: - Storage

/// Whether the projects intro sheet (three pages on how projects work) was
/// seen on this install.
@MainActor
protocol ProjectsIntroStoring: AnyObject {
    var hasSeen: Bool { get }
    func markSeen()
}

/// `UserDefaults`, like the push prompt after an update
/// (`PushUpdatePromptPreferences`). Not kept by Settings › "Delete All
/// Accounts" (`AppPreferencesWipePolicy`): after a reset the intro shows
/// again, like the onboarding.
@MainActor
final class ProjectsIntroPreferences: ProjectsIntroStoring {
    static let seenKey = "projectsIntro.seen"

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
final class InMemoryProjectsIntroStore: ProjectsIntroStoring {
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
enum ProjectsIntroStoreFactory {

    /// The live store, or in the DEBUG fake data mode one in memory for the
    /// whole launch: already seen (UI tests that open the projects list are
    /// never blocked by the sheet) unless `-StackFakeProjectsIntro YES`,
    /// which shows it on the first visit of each launch.
    static func make() -> ProjectsIntroStoring {
        #if DEBUG
        if FakeDataMode.current.isEnabled {
            return fakeStore
        }
        #endif
        return ProjectsIntroPreferences()
    }

    #if DEBUG
    static let fakeArgumentKey = "StackFakeProjectsIntro"

    /// One per launch, so leaving the list and coming back doesn't show the
    /// intro again.
    private static let fakeStore = InMemoryProjectsIntroStore(
        hasSeen: !forcesIntro(arguments: ProcessInfo.processInfo.arguments)
    )

    /// `-StackFakeProjectsIntro YES` (also `true` / `1`); the last
    /// occurrence wins.
    static func forcesIntro(arguments: [String]) -> Bool {
        var result = false
        for (index, argument) in arguments.enumerated() where argument == "-\(fakeArgumentKey)" {
            let next = arguments.index(after: index)
            guard next < arguments.endIndex else { continue }
            result = ["YES", "TRUE", "1"].contains(arguments[next].uppercased())
        }
        return result
    }
    #endif
}
