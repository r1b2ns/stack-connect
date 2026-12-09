import Foundation
import StackCore

/// What a Home widget reads (plan `projects.md` §5): every account (the
/// global Home, the default) or only the items one project links.
enum WidgetScope: Hashable, Sendable {
    /// Every account: the global Home, unchanged.
    case everything
    /// Only the items of one project.
    case project(ProjectScope)

    // MARK: Stores

    /// The App Store apps the widgets may show: all of them for
    /// `.everything`, else only the project's.
    func filterAppStoreApps(_ apps: [AppModel]) -> [AppModel] {
        guard case .project(let scope) = self else { return apps }
        return apps.filter { scope.items.contains(.appStoreApp(accountId: $0.accountId, appId: $0.id)) }
    }

    /// The scope's Firebase projects as widget targets (none for
    /// `.everything`), named from `knownNames`.
    func firebaseTargets(knownNames: [String: String] = [:]) -> [HomeWidgetFirebaseTarget] {
        projectScope?.firebaseTargets(knownNames: knownNames) ?? []
    }

    /// The Google Play apps the widgets may show: all of them for
    /// `.everything`, else only the project's (account and package).
    func filterGooglePlaySources(_ sources: [GooglePlayDashboardSource]) -> [GooglePlayDashboardSource] {
        guard case .project(let scope) = self else { return sources }
        return sources.filter {
            scope.items.contains(.googlePlayApp(accountId: $0.account.id, packageName: $0.app.packageName))
        }
    }

    // MARK: Firebase

    /// The Firebase project a Firebase Analytics widget shows.
    ///
    /// - `.everything`: the pinned project (`nil` when none is pinned).
    /// - `.project`: the pinned project while the project still links it;
    ///   otherwise (none pinned, or it was unlinked since) the project's
    ///   first Firebase project (`ProjectScope.firebaseProjects` order).
    ///   `nil` when the project links no Firebase project.
    ///
    /// - Parameter knownNames: display names by `HomeWidgetFirebaseTarget.id`
    ///   (the widgets' snapshot), for a project that was never pinned.
    func firebaseTarget(
        for configuration: HomeWidgetConfiguration,
        knownNames: [String: String] = [:]
    ) -> HomeWidgetFirebaseTarget? {
        guard case .project(let scope) = self else { return configuration.firebaseProject }
        if let pinned = configuration.firebaseProject,
           scope.linksFirebaseProject(accountId: pinned.accountId, projectId: pinned.projectId) {
            return pinned
        }
        return scope.firebaseTargets(knownNames: knownNames).first
    }

    // MARK: Gallery

    /// Whether a widget of `kind` has anything to show in this scope: every
    /// kind for `.everything`; in a project, the kinds whose services the
    /// project links (the gallery hides the others).
    ///
    /// The project-only kinds (`HomeWidgetKind.isProjectOnly`) are never fed
    /// on the global Home.
    func canFeed(_ kind: HomeWidgetKind) -> Bool {
        guard case .project(let scope) = self else { return !kind.isProjectOnly }
        return kind.canBeFed(by: scope.services)
    }

    /// Whether the widgets show `repository`: every
    /// repository for `.everything`, else the project's repository links,
    /// by host and path (the same repository reached through another
    /// account of the host counts).
    func includesRepository(_ repository: CodeRepository) -> Bool {
        guard case .project(let scope) = self else { return true }
        return scope.items.contains { item in
            if case .repository(_, let host, let path) = item {
                return host == repository.host && path == repository.fullPath
            }
            return false
        }
    }

    /// The project, `nil` for `.everything`.
    var projectScope: ProjectScope? {
        if case .project(let scope) = self { return scope }
        return nil
    }
}

/// The items one project links, as its widgets read them.
struct ProjectScope: Hashable, Sendable {
    let projectId: UUID
    let items: Set<LinkedItemRef>

    init(projectId: UUID, items: Set<LinkedItemRef>) {
        self.projectId = projectId
        self.items = items
    }

    init(project: ProjectModel) {
        self.init(projectId: project.id, items: Set(project.links.map(\.item)))
    }

    /// The services of the items (unknown links left out).
    var services: Set<ProjectLinkService> {
        Set(items.compactMap(\.service))
    }

    /// The Firebase projects the project reaches: its Firebase project links
    /// and the projects of its Firebase app links, each once, sorted by
    /// account then project id (a stable "first" for the widgets' default).
    var firebaseProjects: [FirebaseProjectRef] {
        let refs = Set(items.compactMap { item -> FirebaseProjectRef? in
            switch item {
            case .firebaseProject(let accountId, let projectId),
                 .firebaseApp(let accountId, let projectId, _):
                return FirebaseProjectRef(accountId: accountId, projectId: projectId)
            default:
                return nil
            }
        })
        return refs.sorted { ($0.accountId, $0.projectId) < ($1.accountId, $1.projectId) }
    }

    func linksFirebaseProject(accountId: String, projectId: String) -> Bool {
        firebaseProjects.contains(FirebaseProjectRef(accountId: accountId, projectId: projectId))
    }

    /// `firebaseProjects` as widget targets, named from `knownNames` (by
    /// `HomeWidgetFirebaseTarget.id`) or, when unknown, by their project id.
    func firebaseTargets(knownNames: [String: String] = [:]) -> [HomeWidgetFirebaseTarget] {
        firebaseProjects.map { ref in
            let id = FirebaseAnalyticsWidgetProject.id(accountId: ref.accountId, projectId: ref.projectId)
            return HomeWidgetFirebaseTarget(accountId: ref.accountId, projectId: ref.projectId,
                                            displayName: knownNames[id] ?? ref.projectId)
        }
    }
}

/// A Firebase project of one account.
struct FirebaseProjectRef: Hashable, Sendable {
    let accountId: String
    let projectId: String
}

// MARK: - Kind

extension HomeWidgetKind {

    /// The services that can feed the widget: a project dashboard offers the
    /// kind only when the project links one of them.
    var feedingServices: Set<ProjectLinkService> {
        switch self {
        case .inReview, .awaitingRelease, .recentReviews,
             .currentRelease, .ratingAllStores, .projectApps:
            return [.appStore, .googlePlay]
        case .firebaseRealtime, .firebaseActiveUsers, .firebaseStability, .remoteConfig:
            return [.firebase]
        case .crashesByRelease:
            return [.firebase, .appStore, .googlePlay]
        case .downloads, .testFlight:
            return [.appStore]
        case .playTracks:
            return [.googlePlay]
        case .codeCI, .runningPipelines:
            return Set(CodeHostKind.allCases.map(ProjectLinkService.repository))
        }
    }

    /// Whether a project linking `services` can feed the widget: one of its
    /// `feedingServices`, except Crashes by Release, which crosses a Firebase
    /// project with store releases and needs both.
    func canBeFed(by services: Set<ProjectLinkService>) -> Bool {
        switch self {
        case .crashesByRelease:
            return services.contains(.firebase) && !services.isDisjoint(with: [.appStore, .googlePlay])
        default:
            return !feedingServices.isDisjoint(with: services)
        }
    }
}

// MARK: - Snapshot names

extension FirebaseAnalyticsWidgetSnapshot {
    /// Project names by `HomeWidgetFirebaseTarget.id`.
    var projectNames: [String: String] {
        Dictionary(projects.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
    }
}
