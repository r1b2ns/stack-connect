import Foundation

// MARK: - Steps

/// The user-facing steps of `AccountCascadeDeleter`, its 13 phases grouped.
/// Only the steps that apply to the account's provider are part of its
/// `AccountDeletionPlan`. Raw values are stable (tests, logs).
enum AccountDeletionStep: String, CaseIterable, Sendable {
    /// Every read, before anything is deleted (cascade preamble).
    case preparing
    /// Phase 1: the apps and versions (App Store Connect), the cached app
    /// list (Google Play) or the repository list (code hosts).
    case removingItems
    /// Phases 2–8 (before the projects): reply templates, Play caches,
    /// drafts, Today snapshots, normalized records.
    case clearingCache
    /// Phase 8: the account's items in every project.
    case unlinkingProjects
    /// Phase 9: the push webhooks, on the provider and on the relay.
    case turningOffPush
    /// Phase 10: the `AccountModel`.
    case removingAccount
    /// Phase 11: the Keychain credentials.
    case deletingCredentials
    /// Phases 12–13: the Google login or the Apple ID session, when no
    /// other account uses it.
    case signingOut
}

/// Where a step is (the DS step states, `StackStepState`).
typealias AccountDeletionStepState = StackStepState

/// What the cascade reports while it runs.
enum AccountDeletionEvent: Equatable, Sendable {
    /// The reads are done: the steps that apply, with their counts.
    case planned(AccountDeletionPlan)
    case step(AccountDeletionStep, AccountDeletionStepState)
}

/// Receives the cascade's progress, on the main actor.
typealias AccountDeletionProgressHandler = @MainActor (AccountDeletionEvent) -> Void

/// The steps that apply to one account, known once its data was read.
struct AccountDeletionPlan: Equatable, Sendable {

    enum SignOut: String, Equatable, Sendable {
        case google
        case appleId
    }

    var steps: [AccountDeletionStep]
    /// Apps (App Store Connect, Google Play) or repositories (code hosts).
    var itemCount: Int = 0
    /// App Store Connect versions.
    var versionCount: Int = 0
    /// Repositories or apps whose push webhooks are on.
    var pushTargetCount: Int = 0
    var signOut: SignOut?

    /// The steps known from the provider alone, before anything was read:
    /// shown while the cascade prepares (no push step, no sign-out step:
    /// they need the reads).
    static func provisional(for providerType: ProviderType) -> AccountDeletionPlan {
        AccountDeletionPlan(steps: steps(for: providerType, hasPush: false, signOut: nil))
    }

    static func steps(
        for providerType: ProviderType,
        hasPush: Bool,
        signOut: SignOut?
    ) -> [AccountDeletionStep] {
        var steps: [AccountDeletionStep] = [.preparing]
        // Firebase keeps no app or repository list of its own.
        if providerType != .firebase {
            steps.append(.removingItems)
        }
        steps += [.clearingCache, .unlinkingProjects]
        if hasPush {
            steps.append(.turningOffPush)
        }
        steps += [.removingAccount, .deletingCredentials]
        if signOut != nil {
            steps.append(.signingOut)
        }
        return steps
    }
}

// MARK: - Result

/// A webhook left behind on the provider (best effort removal failed).
/// Never holds the webhook's delivery URL (the relay's host).
struct AccountDeletionLeftover: Equatable, Hashable, Sendable {
    /// "owner/repo" or the app's name.
    let name: String
    /// The page that lists the webhook ("Settings › Webhooks"), when known.
    let settingsURL: URL?
    /// The relay hook it delivered to was removed: it no longer reaches
    /// StackConnect.
    let isDisconnected: Bool
    /// What it hooked, unique within its account (the relay hook id), so two
    /// leftovers with the same name stay apart. Never a URL.
    var itemId: String? = nil
}

/// What a deletion removed, and what it couldn't (best effort steps).
struct AccountDeletionResult: Equatable, Sendable {
    var itemCount = 0
    var versionCount = 0
    var projectLinksRemoved = 0
    var webhookCount = 0
    var leftovers: [AccountDeletionLeftover] = []
    var credentialsDeleted = false

    var webhooksRemoved: Int { max(webhookCount - leftovers.count, 0) }
}

/// What a push service's `removeAll(of:)` did: how many webhooks it tried
/// to remove and which stayed on the provider.
struct PushHookRemovalReport: Equatable, Sendable {
    var total = 0
    var leftovers: [AccountDeletionLeftover] = []

    static let none = PushHookRemovalReport()

    static func + (lhs: PushHookRemovalReport, rhs: PushHookRemovalReport) -> PushHookRemovalReport {
        PushHookRemovalReport(total: lhs.total + rhs.total, leftovers: lhs.leftovers + rhs.leftovers)
    }
}

// MARK: - Webhook settings pages

extension CodeHostKind {
    /// The repository page listing its webhooks, from its web page:
    /// GitHub `…/settings/hooks`, GitLab `…/-/hooks`, Azure DevOps the
    /// project's service hooks.
    func webhookSettingsURL(for repository: CodeRepository) -> URL? {
        guard let web = repository.webURL else { return nil }
        switch self {
        case .github:
            return web.appending(path: "settings/hooks")
        case .gitlab:
            return web.appending(path: "-/hooks")
        case .azureDevOps:
            // https://dev.azure.com/{org}/{project}/_git/{repo} →
            // https://dev.azure.com/{org}/{project}/_settings/serviceHooks
            var components = web.pathComponents.filter { $0 != "/" }
            guard let gitIndex = components.firstIndex(of: "_git") else { return nil }
            components = Array(components[..<gitIndex]) + ["_settings", "serviceHooks"]
            var url = URLComponents(url: web, resolvingAgainstBaseURL: false)
            url?.path = "/" + components.joined(separator: "/")
            url?.query = nil
            return url?.url
        }
    }
}
