import SwiftUI

// MARK: - Kind

enum HomeWidgetKind: String, Codable, CaseIterable, Hashable, Identifiable {
    case inReview
    case awaitingRelease
    case recentReviews
    /// Firebase Analytics widgets: each pins one Firebase project
    /// (`HomeWidgetConfiguration.firebaseProject`), so several can be added.
    case firebaseRealtime
    case firebaseActiveUsers
    case firebaseStability
    /// Project dashboards only (`isProjectOnly`, plan `projects.md` §5):
    /// combined widgets reading every store of one project.
    case currentRelease
    case ratingAllStores
    case crashesByRelease
    case downloads
    case playTracks
    case remoteConfig
    case testFlight
    /// One row per linked store app: the white-label overview.
    case projectApps
    /// The linked repositories' CI (latest run on the default branch) and
    /// open pull / merge requests: GitHub, GitLab, Azure DevOps.
    case codeCI
    /// The CI runs running or queued right now in the watched repositories
    /// of every code host account (global Home) or of the project's linked
    /// repositories (project dashboard), from what the code host sync stores.
    case runningPipelines

    var id: String { rawValue }

    /// Offered on project dashboards only: they read one project's links
    /// (combined across stores, or per linked item) and have nothing
    /// sensible to show for "every account" on the global Home.
    var isProjectOnly: Bool {
        switch self {
        case .inReview, .awaitingRelease, .recentReviews,
             .firebaseRealtime, .firebaseActiveUsers, .firebaseStability,
             .runningPipelines:
            return false
        case .currentRelease, .ratingAllStores, .crashesByRelease, .downloads,
             .playTracks, .remoteConfig, .testFlight, .projectApps, .codeCI:
            return true
        }
    }

    /// The account category whose data the widget shows: Customize Widgets
    /// groups its gallery by it (`WidgetGallery`).
    var category: AccountCategory {
        switch self {
        case .inReview, .awaitingRelease, .recentReviews,
             .currentRelease, .ratingAllStores, .downloads, .playTracks,
             .testFlight, .projectApps:
            return .stores
        case .firebaseRealtime, .firebaseActiveUsers, .firebaseStability,
             .crashesByRelease, .remoteConfig:
            return .growth
        case .codeCI, .runningPipelines:
            return .code
        }
    }

    /// The sizes Customize Widgets offers (the first is the default of a
    /// new widget only when `.expanded` is not offered).
    var supportedSizes: [HomeWidgetSize] {
        switch self {
        case .projectApps: return [.expanded]
        default:           return [.compact, .expanded]
        }
    }

    /// The widget draws numbers of the Firebase Analytics widgets' snapshot:
    /// the dashboard refreshes the Firebase projects it shows.
    var readsFirebaseSnapshot: Bool {
        requiresFirebaseProject || self == .crashesByRelease
    }

    /// The widget shows one Firebase project, picked when it is added.
    var requiresFirebaseProject: Bool {
        switch self {
        case .inReview, .awaitingRelease, .recentReviews,
             .currentRelease, .ratingAllStores, .crashesByRelease, .downloads,
             .playTracks, .remoteConfig, .testFlight, .projectApps, .codeCI,
             .runningPipelines:
            return false
        case .firebaseRealtime, .firebaseActiveUsers, .firebaseStability:
            return true
        }
    }

    /// Whether the app offers the kind under `featureFlags`. Running
    /// Pipelines reads what the code host sync stores, which runs only with
    /// flag `today` ON and a code host's account flag ON
    /// (`SyncService.isSynced`); every other kind is always offered.
    func isAvailable(featureFlags: FeatureFlags) -> Bool {
        switch self {
        case .runningPipelines:
            return featureFlags.isEnabled(.today)
                && CodeHostKind.allCases.contains { featureFlags.canAddAccounts(of: $0.providerType) }
        default:
            return true
        }
    }

    var displayName: String {
        switch self {
        case .inReview:
            return String(localized: "In Review")
        case .awaitingRelease:
            return String(localized: "Awaiting Release")
        case .recentReviews:
            return String(localized: "Recent Reviews")
        case .firebaseRealtime:
            return String(localized: "Realtime Users", comment: "Widget name: a Firebase project's users in the last 30 minutes.")
        case .firebaseActiveUsers:
            return String(localized: "Active Users", comment: "Widget name: a Firebase project's daily, weekly and monthly active users.")
        case .firebaseStability:
            return String(localized: "Stability", comment: "Widget name: a Firebase project's crash-free users rate.")
        case .currentRelease:
            return String(localized: "Current Release", comment: "Widget name (project dashboard): the latest version across the project's App Store and Google Play apps, with each platform's state.")
        case .ratingAllStores:
            return String(localized: "Ratings", comment: "Widget name (project dashboard): average rating and unanswered reviews across the project's store apps.")
        case .crashesByRelease:
            return String(localized: "Crashes by Release", comment: "Widget name (project dashboard): crash-free users with the store releases of the period.")
        case .downloads:
            return String(localized: "Downloads", comment: "Widget name (project dashboard): App Store first-time downloads of the project's apps.")
        case .playTracks:
            return String(localized: "Google Play Tracks", comment: "Widget name (project dashboard): the Google Play tracks and rollouts of the project's Android apps.")
        case .remoteConfig:
            return String(localized: "Remote Config", comment: "Widget name (project dashboard): last publish and parameters of the project's Firebase Remote Config.")
        case .testFlight:
            return String(localized: "TestFlight", comment: "Widget name (project dashboard): the latest build and testers of the project's App Store apps.")
        case .projectApps:
            return String(localized: "Project Apps", comment: "Widget name (project dashboard): one row per linked store app with its current version and status.")
        case .codeCI:
            return String(localized: "CI & Pull Requests", comment: "Widget name (project dashboard): the latest CI run and open pull / merge requests of the project's repositories (GitHub, GitLab, Azure DevOps).")
        case .runningPipelines:
            return String(localized: "Running Pipelines", comment: "Widget name: the CI pipelines (GitHub Actions, GitLab, Azure DevOps) running or queued right now.")
        }
    }

    var summary: String {
        switch self {
        case .inReview:
            return String(localized: "Apps waiting on review", comment: "Customize Widgets: summary of the In Review widget (App Store and Google Play).")
        case .awaitingRelease:
            return String(localized: "Approved releases and staged rollouts", comment: "Customize Widgets: summary of the Awaiting Release widget (App Store and Google Play).")
        case .recentReviews:
            return String(localized: "Latest customer reviews across your apps")
        case .firebaseRealtime:
            return String(localized: "Users in the last 30 minutes of a Firebase project", comment: "Customize Widgets: summary of the Realtime Users widget.")
        case .firebaseActiveUsers:
            return String(localized: "Daily, weekly and monthly active users of a Firebase project", comment: "Customize Widgets: summary of the Active Users widget.")
        case .firebaseStability:
            return String(localized: "Crash-free users of a Firebase project", comment: "Customize Widgets: summary of the Stability widget.")
        case .currentRelease:
            return String(localized: "The latest version and its state on each store", comment: "Customize Widgets: summary of the Current Release widget (project dashboard).")
        case .ratingAllStores:
            return String(localized: "Average rating and unanswered reviews across stores", comment: "Customize Widgets: summary of the Ratings widget (project dashboard).")
        case .crashesByRelease:
            return String(localized: "Crash-free users with the releases of the period", comment: "Customize Widgets: summary of the Crashes by Release widget (project dashboard).")
        case .downloads:
            return String(localized: "App Store first-time downloads", comment: "Customize Widgets: summary of the Downloads widget (project dashboard).")
        case .playTracks:
            return String(localized: "Google Play tracks and rollout percentage", comment: "Customize Widgets: summary of the Google Play Tracks widget (project dashboard).")
        case .remoteConfig:
            return String(localized: "Last publish and number of parameters", comment: "Customize Widgets: summary of the Remote Config widget (project dashboard).")
        case .testFlight:
            return String(localized: "Latest build, beta groups and testers", comment: "Customize Widgets: summary of the TestFlight widget (project dashboard).")
        case .projectApps:
            return String(localized: "Every linked app with its version and status", comment: "Customize Widgets: summary of the Project Apps widget (project dashboard).")
        case .codeCI:
            return String(localized: "Latest CI run on the default branch and open pull requests", comment: "Customize Widgets: summary of the CI & Pull Requests widget (project dashboard).")
        case .runningPipelines:
            return String(localized: "CI runs in progress or queued right now", comment: "Customize Widgets: summary of the Running Pipelines widget.")
        }
    }

    var systemImage: String {
        switch self {
        case .inReview:
            return "magnifyingglass.circle.fill"
        case .awaitingRelease:
            return "paperplane.circle.fill"
        case .recentReviews:
            return "star.bubble.fill"
        case .firebaseRealtime:
            return "dot.radiowaves.left.and.right"
        case .firebaseActiveUsers:
            return "person.2.fill"
        case .firebaseStability:
            return "checkmark.shield.fill"
        case .currentRelease:
            return "shippingbox.fill"
        case .ratingAllStores:
            return "star.fill"
        case .crashesByRelease:
            return "waveform.path.ecg"
        case .downloads:
            return "arrow.down.circle.fill"
        case .playTracks:
            return "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .remoteConfig:
            return "slider.horizontal.3"
        case .testFlight:
            return "airplane.circle.fill"
        case .projectApps:
            return "square.grid.2x2.fill"
        case .codeCI:
            return "chevron.left.forwardslash.chevron.right"
        case .runningPipelines:
            return "arrow.triangle.2.circlepath"
        }
    }

    var tintColor: Color {
        switch self {
        case .inReview:
            return .orange
        case .awaitingRelease:
            return .blue
        case .recentReviews:
            return .yellow
        case .firebaseRealtime:
            return .blue
        case .firebaseActiveUsers:
            return .purple
        case .firebaseStability:
            return .green
        case .currentRelease:
            return .indigo
        case .ratingAllStores:
            return .yellow
        case .crashesByRelease:
            return .red
        case .downloads:
            return .blue
        case .playTracks:
            return .green
        case .remoteConfig:
            return .orange
        case .testFlight:
            return .cyan
        case .projectApps:
            return .purple
        case .codeCI:
            return .teal
        case .runningPipelines:
            return .blue
        }
    }
}

// MARK: - Size

enum HomeWidgetSize: String, Codable, Hashable {
    case compact
    case expanded
}

// MARK: - Configuration

struct HomeWidgetConfiguration: Identifiable, Codable, Hashable {
    let id: UUID
    let kind: HomeWidgetKind
    var size: HomeWidgetSize
    /// The project a Firebase Analytics widget shows; `nil` for every other
    /// kind. Optional, so configurations saved before it existed still decode.
    var firebaseProject: HomeWidgetFirebaseTarget?

    init(
        id: UUID = UUID(),
        kind: HomeWidgetKind,
        size: HomeWidgetSize = .expanded,
        firebaseProject: HomeWidgetFirebaseTarget? = nil
    ) {
        self.id = id
        self.kind = kind
        self.size = size
        self.firebaseProject = firebaseProject
    }
}

/// A Firebase project pinned by a Home widget.
struct HomeWidgetFirebaseTarget: Codable, Hashable, Sendable, Identifiable {
    let accountId: String
    /// The Firebase project id.
    let projectId: String
    /// The project's name when it was pinned (shown until the snapshot knows it).
    var displayName: String
    /// The account's name, to tell two accounts' projects apart.
    var accountName: String?

    /// The project's entry in `FirebaseAnalyticsWidgetSnapshot`.
    var id: String { FirebaseAnalyticsWidgetProject.id(accountId: accountId, projectId: projectId) }

    init(accountId: String, projectId: String, displayName: String, accountName: String? = nil) {
        self.accountId = accountId
        self.projectId = projectId
        self.displayName = displayName
        self.accountName = accountName
    }

    init(_ project: FirebaseAnalyticsWidgetProject) {
        self.init(accountId: project.accountId, projectId: project.projectId,
                  displayName: project.displayName, accountName: project.accountName)
    }
}

// MARK: - Protocol

@MainActor
protocol HomeWidget: AnyObject {
    static var kind: HomeWidgetKind { get }
    var configuration: HomeWidgetConfiguration { get }
    var isLoading: Bool { get }
    func load() async
    func makeView() -> AnyView
}

extension HomeWidget {
    var id: UUID { configuration.id }
    var kind: HomeWidgetKind { Self.kind }
}
