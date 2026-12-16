import SwiftUI
import StackProtocols

// MARK: - Step

/// One screen of the first-launch onboarding, in order: three welcome pages,
/// the profile, the connect loops (Code, Mobile, Analytics), then — with flag
/// `projects` — what Projects are and the creation of projects, then — on
/// iOS 17.2+ with an account connected — the StackConnect Push pages, and
/// last the app lock
/// (Face ID) when the device can use it and it is still off.
enum OnboardingStep: Hashable {
    /// Welcome page 1, 2 or 3.
    case welcome(Int)
    case profile
    /// A connect loop: `.code`, `.stores` (Mobile) or `.growth` (Analytics).
    case connect(AccountCategory)
    case projectsIntro
    case projectSuggestions
    case projectName
    case projectItems
    /// One store's (or Code's) items, grouped by company, pushed from Link
    /// Items. Selections are the draft's: shared with Link Items.
    case projectItemsProvider(AccountProviderGroup.Kind)
    case projectReview
    case projectCreated
    /// The StackConnect Push pages (`Modules/PushOnboarding`, no feature
    /// flag): their own header, steps and buttons. Every way
    /// out of the onboarding passes through them once when they are offered.
    case push
    /// The last step: turn on the app lock. Every way out of the onboarding
    /// passes through it when it is offered.
    case appLock

    static let welcomePageCount = 3
    /// `source` of a welcome page's `screen_view` reached by a swipe.
    static let swipeSource = "swipe"
    /// The connect loops, in the order they are offered.
    static let connectOrder: [AccountCategory] = [.code, .stores, .growth]

    var isWelcome: Bool {
        if case .welcome = self { return true }
        return false
    }

    /// The steps of a project's creation (after the Projects intro).
    var isProjectCreation: Bool {
        switch self {
        case .projectSuggestions, .projectName, .projectItems, .projectItemsProvider, .projectReview, .projectCreated:
            return true
        case .welcome, .profile, .connect, .projectsIntro, .push, .appLock:
            return false
        }
    }

    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .welcome:            return .onboardingWelcome
        case .profile:            return .onboardingProfile
        case .connect:            return .onboardingConnect
        case .projectsIntro:      return .onboardingProjects
        case .projectSuggestions: return .onboardingProjectSuggestions
        case .projectName:        return .onboardingProjectName
        case .projectItems:       return .onboardingProjectItems
        case .projectItemsProvider: return .onboardingProjectItemsProvider
        case .projectReview:      return .onboardingProjectReview
        case .projectCreated:     return .onboardingProjectCreated
        case .push:               return .onboardingPush
        case .appLock:            return .onboardingAppLock
        }
    }

    /// The `screen_view` parameters of the step (`page`, `category`).
    var screenParameters: [String: AnalyticsValue] {
        switch self {
        case .welcome(let page):
            return [AnalyticsParameterKey.page: .int(page)]
        case .connect(let category):
            return [AnalyticsParameterKey.category: .string(category.rawValue)]
        case .projectItemsProvider(let kind):
            return [AnalyticsParameterKey.kind: .string(kind.onboardingAnalyticsValue)]
        case .profile, .projectsIntro, .projectSuggestions, .projectName, .projectItems, .projectReview, .projectCreated, .push, .appLock:
            return [:]
        }
    }

    /// The `scope` of Skip on this step.
    var skipScope: String {
        if isWelcome { return "intro" }
        return isProjectCreation ? "project" : "step"
    }
}

// MARK: - Profile

/// "What do you do?": picks the widgets the Home starts with. Raw values are
/// persisted and sent to analytics: never change them.
enum OnboardingProfile: String, CaseIterable, Identifiable, Hashable {
    case developer
    case marketing
    case manager
    case support
    case admin
    case other

    var id: String { rawValue }

    /// Preference key of the chosen profile (wiped by Delete All Accounts).
    static let storageKey = "onboarding.profile"

    /// The Home's widgets for the profile, in order (prototype `Profiles`).
    var homeWidgets: [HomeWidgetKind] {
        switch self {
        case .developer: return [.runningPipelines, .inReview, .awaitingRelease, .firebaseStability]
        case .marketing: return [.firebaseActiveUsers, .firebaseRealtime, .recentReviews]
        case .manager:   return [.inReview, .awaitingRelease, .firebaseActiveUsers, .firebaseStability]
        case .support:   return [.recentReviews, .firebaseStability, .inReview]
        case .admin:     return [.inReview, .awaitingRelease, .runningPipelines, .firebaseActiveUsers]
        case .other:     return [.inReview, .recentReviews, .firebaseActiveUsers]
        }
    }

    var title: String {
        switch self {
        case .developer:
            return String(localized: "onboarding.profile.developer", defaultValue: "Developer", comment: "Onboarding profile tile: someone who builds the app.")
        case .marketing:
            return String(localized: "onboarding.profile.marketing", defaultValue: "Marketing", comment: "Onboarding profile tile: someone who markets the app.")
        case .manager:
            return String(localized: "onboarding.profile.manager", defaultValue: "Manager", comment: "Onboarding profile tile: a product or project manager.")
        case .support:
            return String(localized: "onboarding.profile.support", defaultValue: "Customer Support", comment: "Onboarding profile tile: someone who answers customers.")
        case .admin:
            return String(localized: "onboarding.profile.admin", defaultValue: "Admin", comment: "Onboarding profile tile: someone who manages accounts and access.")
        case .other:
            return String(localized: "onboarding.profile.other", defaultValue: "Other", comment: "Onboarding profile tile: none of the other roles.")
        }
    }

    var blurb: String {
        switch self {
        case .developer:
            return String(localized: "Pipelines, builds and releases", comment: "Onboarding profile tile: what a developer follows.")
        case .marketing:
            return String(localized: "Users, growth and reviews", comment: "Onboarding profile tile: what marketing follows.")
        case .manager:
            return String(localized: "Release status and health", comment: "Onboarding profile tile: what a manager follows.")
        case .support:
            return String(localized: "Reviews and crashes", comment: "Onboarding profile tile: what customer support follows.")
        case .admin:
            return String(localized: "Accounts, access and releases", comment: "Onboarding profile tile: what an admin follows.")
        case .other:
            return String(localized: "A bit of everything", comment: "Onboarding profile tile: the Other profile's description.")
        }
    }

    var systemImage: String {
        switch self {
        case .developer: return "hammer.fill"
        case .marketing: return "megaphone.fill"
        case .manager:   return "chart.bar.fill"
        case .support:   return "bubble.left.and.bubble.right.fill"
        case .admin:     return "person.badge.key.fill"
        case .other:     return "square.grid.2x2.fill"
        }
    }
}

// MARK: - Providers

extension ProviderType {

    /// The `kind` value of the onboarding events: a fixed catalog name.
    var onboardingAnalyticsValue: String {
        switch self {
        case .apple:       return "app_store_connect"
        case .googlePlay:  return "google_play"
        case .firebase:    return "firebase"
        case .github:      return "github"
        case .gitlab:      return "gitlab"
        case .azureDevOps: return "azure_devops"
        }
    }

    /// What the provider brings, under its name in a connect loop.
    var onboardingHint: String {
        switch self {
        case .github:
            return String(localized: "Actions, pull requests, releases", comment: "Onboarding connect loop: what a GitHub account brings.")
        case .gitlab:
            return String(localized: "Pipelines, merge requests, tags", comment: "Onboarding connect loop: what a GitLab account brings.")
        case .azureDevOps:
            return String(localized: "Pipelines, pull requests, approvals", comment: "Onboarding connect loop: what an Azure DevOps account brings.")
        case .apple:
            return String(localized: "Apps, builds, reviews, TestFlight", comment: "Onboarding connect loop: what an App Store Connect account brings.")
        case .googlePlay:
            return String(localized: "Releases, tracks, reviews", comment: "Onboarding connect loop: what a Google Play account brings.")
        case .firebase:
            return String(localized: "Users, realtime, stability, Remote Config", comment: "Onboarding connect loop: what a Firebase account brings.")
        }
    }
}

extension AccountProviderGroup.Kind {

    /// The `kind` value of the onboarding's Link Items events: the store's
    /// catalog name (`ProviderType.onboardingAnalyticsValue`), or "code".
    var onboardingAnalyticsValue: String {
        switch self {
        case .provider(let provider): return provider.onboardingAnalyticsValue
        case .category(let category): return category.rawValue
        }
    }
}

/// The providers each connect loop offers: only those new accounts may be
/// added to (`FeatureFlags.canAddAccounts(of:)`: Google Play follows its
/// flag). A loop with no provider is skipped.
enum OnboardingConnectCatalog {

    static func providers(for category: AccountCategory, featureFlags: FeatureFlags) -> [ProviderType] {
        let all: [ProviderType]
        switch category {
        case .code:   all = [.github, .gitlab, .azureDevOps]
        case .stores: all = [.apple, .googlePlay]
        case .growth: all = [.firebase]
        }
        return all.filter(featureFlags.canAddAccounts)
    }
}

// MARK: - Connected accounts

/// An account of the current connect loop's category, under its title.
struct OnboardingAccountRow: Identifiable, Hashable {
    let id: String
    let name: String
    let provider: ProviderType
    /// Its first sync after it was connected: running, done or failed.
    let syncStatus: StackSyncStatusLabel.Status

    var isSyncing: Bool { syncStatus == .syncing }
}

// MARK: - Projects

/// The project being made in the onboarding.
struct OnboardingProjectDraft: Equatable {
    var name = ""
    var color: StackProjectColor = .blue
    /// The checked items, in the order they were checked.
    var items: [StackProjectItem] = []
    /// The product suggestion the project started from, if any.
    var suggestion: ProjectSuggestion?
    /// Optional, typed on Review; trimmed on save, `nil` when empty.
    var description = ""
    /// The name when Review last opened: an edit there differs from it.
    var reviewNameBaseline: String?
    /// The name was changed on Review (kept after Back from Review).
    var wasNameEditedInReview = false

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The name differs from what Review opened with (now, or on an earlier visit).
    var isNameEditedInReview: Bool {
        wasNameEditedInReview || reviewNameBaseline.map { $0 != trimmedName } == true
    }
}

/// One linkable item on the Link Items step.
struct OnboardingProjectItemRow: Identifiable, Hashable {
    let item: StackProjectItem
    let provider: ProviderType
    let title: String
    /// "Account · identifier": the Suggested rows, where items of several
    /// stores and accounts mix.
    let subtitle: String
    /// Bundle ID, package name, project ID or repository path: the rows of a
    /// provider's screen, already under their company.
    let detail: String?
    /// The company the item comes from: the account (App Store Connect team,
    /// Google Play developer account, Firebase account), or a repository's
    /// owner or organization (its account's name when the path has none).
    let company: String
    let iconURL: URL?
    var id: StackProjectItem { item }

    /// The search of a provider's screen: name and identifier.
    func matches(_ query: String) -> Bool {
        StackSearch.matches(query, in: [title, detail])
    }
}

/// A row of Link Items: one store (or Code) with linkable items.
struct OnboardingProjectProviderSummary: Identifiable, Hashable {
    let kind: AccountProviderGroup.Kind
    let itemCount: Int
    let selectedCount: Int
    var id: String { kind.id }
}

/// A section of a provider's screen: the items of one company.
struct OnboardingProjectItemCompany: Identifiable, Hashable {
    /// The company's name folded (case and diacritics): one section per
    /// company even when two accounts spell it differently.
    let id: String
    let name: String
    let rows: [OnboardingProjectItemRow]

    /// Every row is checked: the header offers "Deselect all".
    func isFullySelected(_ selection: Set<StackProjectItem>) -> Bool {
        !rows.isEmpty && rows.allSatisfy { selection.contains($0.item) }
    }
}

/// A section of the Link Items and Review steps: App Store Connect, Google
/// Play, Firebase, then Code.
struct OnboardingProjectItemSection: Identifiable, Hashable {
    let kind: AccountProviderGroup.Kind
    let rows: [OnboardingProjectItemRow]
    var id: String { kind.id }
    var title: String { kind.title }
}

/// A project created during this onboarding.
struct OnboardingCreatedProject: Identifiable, Hashable {
    let id: UUID
    let name: String
    let color: StackProjectColor
    let itemCount: Int
    /// What the push pages offer first in "Choose what sends alerts".
    var items: [StackProjectItem] = []
}

/// How the onboarding ended, as `onboarding_completed` reports it.
enum OnboardingCompletion: String, Equatable {
    case finished
    case skippedProjects = "skipped_projects"
    case noAccounts = "no_accounts"
}
