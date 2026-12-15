#if DEBUG
import Foundation

/// "Choose what sends alerts" on invented items (the prototype's: project
/// Checkout, three acme repositories, two apps, a Google Play app), and a
/// setup that only waits: the fake data mode and the unit tests. Tasks of
/// the kinds in `failingKinds` (`device`, `repo`, `app`, `revenue`) fail.
@MainActor
final class FakePushAlertsSetup: PushAlertsSetting {

    private let itemsProvider: (PushOnboardingContext) -> PushSetupItems
    let failingKinds: Set<String>
    let delay: Duration
    private(set) var performed: [PushSetupTask] = []

    init(items: PushSetupItems, failingKinds: Set<String> = [], delay: Duration = .zero) {
        self.itemsProvider = { _ in items }
        self.failingKinds = failingKinds
        self.delay = delay
    }

    /// Items that follow the context handed over (the whole onboarding in
    /// the fake data mode: what its accounts cover, its project's name).
    init(failingKinds: Set<String> = [], delay: Duration = .zero,
         itemsProvider: @escaping (PushOnboardingContext) -> PushSetupItems) {
        self.itemsProvider = itemsProvider
        self.failingKinds = failingKinds
        self.delay = delay
    }

    func items(for context: PushOnboardingContext) async -> PushSetupItems {
        itemsProvider(context)
    }

    func perform(_ task: PushSetupTask) async throws {
        performed.append(task)
        if delay > .zero { try? await Task.sleep(for: delay) }
        if failingKinds.contains(task.kind) || failingKinds.contains("all") {
            throw PushSetupFailure.generic
        }
    }

    /// The prototype's items for what the accounts cover: stores (apps and
    /// Google Play), code (repositories) or both. `projectName` `nil`: the
    /// "most recent" wording.
    static func catalog(connected: PushConnectedAccounts, projectName: String? = "Checkout") -> PushSetupItems {
        let repositories = ["acme/checkout-ios", "acme/loyalty-android", "acme/platform-api"].map { path in
            PushSetupRepository(id: "fake-github|github:\(path)", accountId: "fake-github", accountName: "acme-mobile",
                                host: .github, fullPath: path)
        }
        let apps = [("1001", "Checkout"), ("1002", "Loyalty")].map { id, name in
            PushSetupApp(id: "fake-asc|\(id)", accountId: "fake-asc", accountName: "iCPlay", name: name, supportsRevenue: true)
        }
        var items = PushSetupItems(projectName: projectName)
        if connected != .code {
            items.apps = apps
            items.googlePlayApps = ["iCPlay Android"]
        }
        if connected != .stores {
            items.repositories = repositories
        }
        return items
    }
}
#endif
