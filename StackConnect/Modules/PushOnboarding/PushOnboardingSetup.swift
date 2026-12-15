import Foundation

// "Choose what sends alerts" and its setup (prototype `items()`, `tasks()`,
// `summary()`; NotificationsByProfile; plan U10): every item is offered to
// every profile, the profile only picks what starts on.

// MARK: - Items

/// A repository whose CI runs can follow on the Lock Screen (Live Activity
/// and failed runs).
struct PushSetupRepository: Equatable, Hashable, Identifiable, Sendable {
    /// `accountId|CodeRepository.id`.
    let id: String
    let accountId: String
    let accountName: String
    let host: CodeHostKind
    /// `CodeRepository.fullPath` ("acme/checkout-ios").
    let fullPath: String
}

/// An App Store Connect app: App Review live, builds, TestFlight feedback.
struct PushSetupApp: Equatable, Hashable, Identifiable, Sendable {
    /// `accountId|appId`.
    let id: String
    let accountId: String
    let accountName: String
    let name: String
    /// Revenue alerts (App Store Server Notifications) need an API key: not
    /// for an account added with an Apple ID.
    let supportsRevenue: Bool
}

/// What "Choose what sends alerts" offers: the project's items (or, without
/// one, the most recent ones).
struct PushSetupItems: Equatable, Sendable {
    /// The project created in the onboarding; `nil`: most recent items.
    var projectName: String?
    var repositories: [PushSetupRepository] = []
    var apps: [PushSetupApp] = []
    /// Google Play apps: revenue alerts need a step in Play Console, so
    /// they are only mentioned.
    var googlePlayApps: [String] = []

    var isEmpty: Bool { repositories.isEmpty && apps.isEmpty && googlePlayApps.isEmpty }

    /// The app revenue alerts are offered for: the first that can have them.
    var revenueApp: PushSetupApp? { apps.first(where: \.supportsRevenue) }
}

/// The revenue alert kinds of the setup. The push service knows two
/// categories: renewals (`revenue_renewals`), and every other kind together
/// (`revenue`).
enum PushRevenueAlertKind: String, CaseIterable, Hashable, Sendable, Identifiable {
    case newSubscriptions
    case renewals
    case refunds
    case cancellations
    case billingProblems

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newSubscriptions:
            return String(localized: "push.onb.revenue.new", defaultValue: "New subscriptions", comment: "Onboarding push setup: revenue alert toggle.")
        case .renewals:
            return String(localized: "push.onb.revenue.renewals", defaultValue: "Subscription renewals", comment: "Onboarding push setup: revenue alert toggle.")
        case .refunds:
            return String(localized: "push.onb.revenue.refunds", defaultValue: "Refunds", comment: "Onboarding push setup: revenue alert toggle.")
        case .cancellations:
            return String(localized: "push.onb.revenue.cancellations", defaultValue: "Cancellations", comment: "Onboarding push setup: revenue alert toggle.")
        case .billingProblems:
            return String(localized: "push.onb.revenue.billing", defaultValue: "Billing problems", comment: "Onboarding push setup: revenue alert toggle.")
        }
    }

    /// The push service's categories for `kinds`.
    static func categories(for kinds: Set<PushRevenueAlertKind>) -> [PushAlertCategory: Bool] {
        [.revenue: !kinds.subtracting([.renewals]).isEmpty, .revenueRenewals: kinds.contains(.renewals)]
    }
}

// MARK: - Selection

/// The toggles of "Choose what sends alerts".
struct PushSetupSelection: Equatable, Sendable {
    var repositoryIds: Set<String> = []
    var appIds: Set<String> = []
    var revenueKinds: Set<PushRevenueAlertKind> = []
    /// My runs / All runs, for every repository.
    var runsScope: CIPushScope = .mine

    /// What starts on for `profile` (NotificationsByProfile: ● on): the first
    /// repository and the first app when the profile follows them, and its
    /// revenue kinds.
    static func defaults(for profile: OnboardingProfile, items: PushSetupItems) -> PushSetupSelection {
        var selection = PushSetupSelection()
        if followsRepositories(profile), let first = items.repositories.first {
            selection.repositoryIds = [first.id]
        }
        if followsApps(profile), let first = items.apps.first {
            selection.appIds = [first.id]
        }
        if let revenueApp = items.revenueApp {
            selection.revenueKinds = revenueKinds(for: profile)
            // Revenue alerts belong to their app and only run while it is on
            // (prototype `tasks()`), so a profile that starts with revenue
            // kinds on also starts with that app on.
            if !selection.revenueKinds.isEmpty { selection.appIds.insert(revenueApp.id) }
        }
        return selection
    }

    /// CI/CD Live Activity and build failed: ● for Developer and Other.
    static func followsRepositories(_ profile: OnboardingProfile) -> Bool {
        profile == .developer || profile == .other
    }

    /// App approved or rejected (and App Review live): ● for Developer,
    /// Manager, Admin and Other.
    static func followsApps(_ profile: OnboardingProfile) -> Bool {
        [.developer, .manager, .admin, .other].contains(profile)
    }

    /// The revenue kinds on (●) by default.
    static func revenueKinds(for profile: OnboardingProfile) -> Set<PushRevenueAlertKind> {
        switch profile {
        case .marketing: return [.newSubscriptions, .refunds, .cancellations]
        case .admin:     return [.newSubscriptions, .refunds, .billingProblems]
        case .developer, .support, .manager, .other: return []
        }
    }
}

// MARK: - Plan

/// One row of "Setting up your alerts".
enum PushSetupTask: Equatable, Hashable, Identifiable, Sendable {
    case registerDevice
    case repository(PushSetupRepository, scope: CIPushScope)
    case appStoreAlerts(PushSetupApp)
    case revenueAlerts(PushSetupApp, kinds: Set<PushRevenueAlertKind>)

    var id: String {
        switch self {
        case .registerDevice:              return "device"
        case .repository(let repo, _):     return "repo.\(repo.id)"
        case .appStoreAlerts(let app):     return "app.\(app.id)"
        case .revenueAlerts(let app, _):   return "revenue.\(app.id)"
        }
    }

    /// `kind` of a failure in fake data launch arguments and analytics.
    var kind: String {
        switch self {
        case .registerDevice: return "device"
        case .repository:     return "repo"
        case .appStoreAlerts: return "app"
        case .revenueAlerts:  return "revenue"
        }
    }

    var title: String {
        switch self {
        case .registerDevice:
            return String(localized: "push.onb.task.device", defaultValue: "Registering this iPhone with StackConnect Push",
                          comment: "Onboarding push setup: first task. Keep 'StackConnect Push' as is.")
        case .repository(let repository, _):
            return String(localized: "push.onb.task.repo", defaultValue: "Creating the webhook on \(repository.fullPath)",
                          comment: "Onboarding push setup: task that creates a repository's webhook. Argument: repository path.")
        case .appStoreAlerts(let app):
            return String(localized: "push.onb.task.app", defaultValue: "Turning on App Store Connect alerts for \(app.name)",
                          comment: "Onboarding push setup: task that turns an app's alerts on. Argument: app name.")
        case .revenueAlerts(let app, _):
            return String(localized: "push.onb.task.revenue", defaultValue: "Turning on revenue alerts for \(app.name)",
                          comment: "Onboarding push setup: task that turns an app's revenue alerts on. Argument: app name.")
        }
    }
}

enum PushSetupPlan {

    /// The tasks for `selection`, in order (prototype `tasks()`): this
    /// iPhone first, then each repository and app, then revenue alerts,
    /// only when a revenue kind is on AND their app (the one named in the
    /// "Revenue alerts" header) is on.
    static func tasks(items: PushSetupItems, selection: PushSetupSelection) -> [PushSetupTask] {
        var tasks: [PushSetupTask] = [.registerDevice]
        tasks += items.repositories.filter { selection.repositoryIds.contains($0.id) }
            .map { .repository($0, scope: selection.runsScope) }
        tasks += items.apps.filter { selection.appIds.contains($0.id) }.map(PushSetupTask.appStoreAlerts)
        if let app = items.revenueApp, !selection.revenueKinds.isEmpty, selection.appIds.contains(app.id) {
            tasks.append(.revenueAlerts(app, kinds: selection.revenueKinds))
        }
        return tasks
    }

    /// The repositories turned on.
    static func repositoryCount(items: PushSetupItems, selection: PushSetupSelection) -> Int {
        items.repositories.filter { selection.repositoryIds.contains($0.id) }.count
    }

    /// The apps turned on (prototype `selCount()`): revenue alerts ride on
    /// their app, so they never add an item.
    static func appCount(items: PushSetupItems, selection: PushSetupSelection) -> Int {
        items.apps.filter { selection.appIds.contains($0.id) }.count
    }

    /// "Turn On Alerts · N items".
    static func itemCount(items: PushSetupItems, selection: PushSetupSelection) -> Int {
        repositoryCount(items: items, selection: selection) + appCount(items: items, selection: selection)
    }

    /// The done page's sentence (prototype `summary()`): what sends alerts
    /// to this iPhone, counting only what was set up.
    static func summary(repositories: Int, apps: Int) -> String {
        switch (repositories, apps) {
        case (0, 0):
            return String(localized: "push.onb.summary.nothing", defaultValue: "Nothing sends alerts yet.",
                          comment: "Onboarding push done page: nothing was turned on.")
        case (let repositories, 0):
            return String(localized: "push.onb.summary.repositories", defaultValue: "\(repositories) repositories send alerts to this iPhone.",
                          comment: "Onboarding push done page. Argument: number of repositories (plural).")
        case (0, let apps):
            return String(localized: "push.onb.summary.apps", defaultValue: "\(apps) apps send alerts to this iPhone.",
                          comment: "Onboarding push done page. Argument: number of apps (plural).")
        case (let repositories, let apps):
            let repositoryText = String(localized: "push.onb.count.repositories", defaultValue: "\(repositories) repositories",
                                        comment: "Onboarding push done page: a number of repositories (plural), joined with a number of apps.")
            let appText = String(localized: "push.onb.count.apps", defaultValue: "\(apps) apps",
                                 comment: "Onboarding push done page: a number of apps (plural), joined with a number of repositories.")
            return String(localized: "push.onb.summary.both", defaultValue: "\(repositoryText) and \(appText) send alerts to this iPhone.",
                          comment: "Onboarding push done page. Arguments: '2 repositories', '1 app'.")
        }
    }
}

// MARK: - Setup state

/// A task's state on "Setting up your alerts".
struct PushSetupTaskRow: Equatable, Identifiable {
    let task: PushSetupTask
    var state: StackStepState
    /// Why it failed.
    var message: String?
    var id: String { task.id }
}

/// A task that could not be done, with what the person reads.
struct PushSetupFailure: Error, Equatable {
    let message: String

    /// Unknown errors: the generic sentence.
    static var generic: PushSetupFailure {
        PushSetupFailure(message: String(localized: "push.onb.task.failed", defaultValue: "Couldn’t be set up. Try again in Settings › Push.",
                                         comment: "Onboarding push setup: a task failed. 'Settings › Push' is the app's own screen."))
    }
}
