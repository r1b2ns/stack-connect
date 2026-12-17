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
    /// The CI runs running or queued right now in the watched repositories
    /// of every code host account, from what the code host sync stores.
    case runningPipelines

    var id: String { rawValue }

    /// The account category whose data the widget shows: Customize Widgets
    /// groups its gallery by it (`WidgetGallery`).
    var category: AccountCategory {
        switch self {
        case .inReview, .awaitingRelease, .recentReviews:
            return .stores
        case .firebaseRealtime, .firebaseActiveUsers, .firebaseStability:
            return .growth
        case .runningPipelines:
            return .code
        }
    }

    /// The widget draws numbers of the Firebase Analytics widgets' snapshot:
    /// the dashboard refreshes the Firebase projects it shows.
    var readsFirebaseSnapshot: Bool {
        requiresFirebaseProject
    }

    /// The widget shows one Firebase project, picked when it is added.
    var requiresFirebaseProject: Bool {
        switch self {
        case .inReview, .awaitingRelease, .recentReviews, .runningPipelines:
            return false
        case .firebaseRealtime, .firebaseActiveUsers, .firebaseStability:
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
