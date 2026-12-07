import AppIntents
import Foundation
import StackCore

// The Firebase Analytics home-screen widgets' data: the project picked in the
// widget's configuration (an App Intent whose options come from the app's
// snapshot), and what each widget draws. Read-only: no network, no Keychain.

// MARK: - Project entity

/// A Firebase project the app listed in the widgets' snapshot.
struct FirebaseProjectEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("Firebase Project", comment: "Home-screen widget configuration: the kind of thing the widget shows.")
    )
    static let defaultQuery = FirebaseProjectEntityQuery()

    /// `FirebaseAnalyticsWidgetProject.id` (account and project).
    let id: String
    let name: String
    let accountName: String?

    var displayRepresentation: DisplayRepresentation {
        if let accountName {
            return DisplayRepresentation(title: "\(name)", subtitle: "\(accountName)")
        }
        return DisplayRepresentation(title: "\(name)")
    }

    init(id: String, name: String, accountName: String?) {
        self.id = id
        self.name = name
        self.accountName = accountName
    }

    init(_ project: FirebaseAnalyticsWidgetProject) {
        self.init(id: project.id, name: project.displayName, accountName: project.accountName)
    }
}

/// The projects of the app's snapshot: the widget can't list them any other
/// way (no credentials, no network).
struct FirebaseProjectEntityQuery: EntityQuery {

    func entities(for identifiers: [FirebaseProjectEntity.ID]) async throws -> [FirebaseProjectEntity] {
        Self.entities(in: FirebaseAnalyticsWidgetDataLoader.load(), matching: identifiers)
    }

    func suggestedEntities() async throws -> [FirebaseProjectEntity] {
        Self.entities(in: FirebaseAnalyticsWidgetDataLoader.load())
    }

    /// A new widget shows the first project until the user picks one.
    func defaultResult() async -> FirebaseProjectEntity? {
        Self.entities(in: FirebaseAnalyticsWidgetDataLoader.load()).first
    }

    /// Every project of `snapshot`, in its order, or those of `identifiers`.
    static func entities(in snapshot: FirebaseAnalyticsWidgetSnapshot?, matching identifiers: [String]? = nil) -> [FirebaseProjectEntity] {
        let projects = snapshot?.projects ?? []
        guard let identifiers else { return projects.map(FirebaseProjectEntity.init) }
        return identifiers.compactMap { id in projects.first { $0.id == id }.map(FirebaseProjectEntity.init) }
    }
}

// MARK: - Configuration intent

/// The configuration of every Firebase Analytics widget: which project.
struct FirebaseProjectWidgetIntent: WidgetConfigurationIntent {
    static let title = LocalizedStringResource("Firebase Project", comment: "Home-screen widget configuration: the kind of thing the widget shows.")
    static let description = IntentDescription(
        LocalizedStringResource("Choose the Firebase project the widget shows.", comment: "Home-screen widget configuration: description of the project setting.")
    )

    @Parameter(title: LocalizedStringResource("Project", comment: "Home-screen widget configuration: the Firebase project setting."))
    var project: FirebaseProjectEntity?

    init() {}

    init(project: FirebaseProjectEntity?) {
        self.project = project
    }
}

// MARK: - State

/// What a Firebase Analytics widget draws.
enum FirebaseAnalyticsWidgetState: Equatable {
    /// The app hasn't written the snapshot yet: "open the app".
    case noSnapshot
    /// The app has no Firebase account.
    case noAccount
    /// No project picked (or the app lists none yet).
    case notChosen
    /// The picked project is no longer in the app (account or project gone).
    case unavailable(name: String)
    /// Picked, but the app hasn't fetched its numbers yet.
    case noData(FirebaseAnalyticsWidgetProject)
    case ready(FirebaseAnalyticsWidgetProject, FirebaseAnalyticsWidgetMetrics)

    /// Resolves the state of the widget configured with `entity`.
    static func resolve(snapshot: FirebaseAnalyticsWidgetSnapshot?, entity: FirebaseProjectEntity?) -> FirebaseAnalyticsWidgetState {
        guard let snapshot else { return .noSnapshot }
        if snapshot.hasNoFirebaseAccount { return .noAccount }
        guard let entity else { return .notChosen }
        guard let project = snapshot.project(id: entity.id) else { return .unavailable(name: entity.name) }
        guard let metrics = project.metrics else { return .noData(project) }
        return .ready(project, metrics)
    }

    var project: FirebaseAnalyticsWidgetProject? {
        switch self {
        case .noData(let project), .ready(let project, _): return project
        case .noSnapshot, .noAccount, .notChosen, .unavailable: return nil
        }
    }

    /// The project's name, or the picked name of a project that's gone.
    var projectName: String? {
        if case .unavailable(let name) = self { return name }
        return project?.displayName
    }

    /// The access to Analytics must be granted in the app (Google sign-in).
    var needsAccess: Bool { project?.needsAccess == true }

    /// Where a tap goes: the project's dashboard when there is one, the
    /// Home's "connect an account" without a Firebase account, the Home
    /// otherwise. Marked `source=widget` (or `widget_connect_account`).
    var url: URL? {
        switch self {
        case .noAccount:
            return WidgetLinkSource.connectAccountURL
        case .noData(let project), .ready(let project, _):
            return project.deepLink.flatMap(URL.init(string:)).map(WidgetLinkSource.marked)
                ?? URL(string: "stackconnect://home?\(WidgetLinkSource.queryItem)")
        case .noSnapshot, .notChosen, .unavailable:
            return URL(string: "stackconnect://home?\(WidgetLinkSource.queryItem)")
        }
    }
}

// MARK: - Loader

/// Reads the snapshot the app writes (`FirebaseAnalyticsWidgetRefresher`).
enum FirebaseAnalyticsWidgetDataLoader {
    static func load() -> FirebaseAnalyticsWidgetSnapshot? {
        let snapshot = FirebaseAnalyticsWidgetSnapshotStore.load()
        if snapshot == nil {
            Log.print.info("[WidgetExtension] No Firebase Analytics snapshot yet")
        }
        return snapshot
    }
}
