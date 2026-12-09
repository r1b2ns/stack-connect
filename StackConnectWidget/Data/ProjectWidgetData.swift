import AppIntents
import Foundation
import StackCore
import WidgetKit

// The project home-screen widget's data (flag `projects`): the project picked
// in the widget's configuration (an App Intent whose options come from the
// app's snapshot) and what the widget draws. Read-only: no network, no
// Keychain. With the flag OFF the app deletes the snapshot, so the
// configuration lists nothing.

// MARK: - Project entity

/// A project the app listed in the project widget's snapshot.
struct ProjectHomeScreenEntity: AppEntity, Hashable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("Project", comment: "Home-screen widget configuration: the kind of thing the project widget shows (a StackConnect project).")
    )
    static let defaultQuery = ProjectHomeScreenEntityQuery()

    /// `ProjectWidgetProject.id` (the project's UUID string).
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(_ project: ProjectWidgetProject) {
        self.init(id: project.id, name: project.name)
    }
}

/// The projects of the app's snapshot: the widget can't list them any other
/// way. No snapshot (never written, or the flag is OFF): none.
struct ProjectHomeScreenEntityQuery: EntityQuery {

    func entities(for identifiers: [ProjectHomeScreenEntity.ID]) async throws -> [ProjectHomeScreenEntity] {
        Self.entities(in: ProjectHomeScreenDataLoader.load(), matching: identifiers)
    }

    func suggestedEntities() async throws -> [ProjectHomeScreenEntity] {
        Self.entities(in: ProjectHomeScreenDataLoader.load())
    }

    /// A new widget shows the first project until the user picks one.
    func defaultResult() async -> ProjectHomeScreenEntity? {
        Self.entities(in: ProjectHomeScreenDataLoader.load()).first
    }

    /// Every project of `snapshot`, in its order, or those of `identifiers`.
    static func entities(in snapshot: ProjectWidgetSnapshot?, matching identifiers: [String]? = nil) -> [ProjectHomeScreenEntity] {
        let projects = snapshot?.projects ?? []
        guard let identifiers else { return projects.map(ProjectHomeScreenEntity.init) }
        return identifiers.compactMap { id in projects.first { $0.id == id }.map(ProjectHomeScreenEntity.init) }
    }
}

// MARK: - Configuration intent

/// The project widget's configuration: which project.
struct ProjectHomeScreenWidgetIntent: WidgetConfigurationIntent {
    static let title = LocalizedStringResource("Project", comment: "Home-screen widget configuration: the kind of thing the project widget shows (a StackConnect project).")
    static let description = IntentDescription(
        LocalizedStringResource("Choose the project the widget shows.", comment: "Home-screen widget configuration: description of the project setting of the project widget.")
    )

    @Parameter(title: LocalizedStringResource("Project", comment: "Home-screen widget configuration: the project setting of the project widget."))
    var project: ProjectHomeScreenEntity?

    init() {}

    init(project: ProjectHomeScreenEntity?) {
        self.project = project
    }
}

// MARK: - State

/// What the project widget draws.
enum ProjectHomeScreenWidgetState: Equatable {
    /// No snapshot: the app never wrote one, or Projects is off.
    case noSnapshot
    /// No project picked (or the app lists none yet).
    case notChosen
    /// The picked project is no longer in the app.
    case unavailable(name: String)
    case ready(ProjectWidgetProject)

    /// Resolves the state of the widget configured with `entity`.
    static func resolve(snapshot: ProjectWidgetSnapshot?, entity: ProjectHomeScreenEntity?) -> ProjectHomeScreenWidgetState {
        guard let snapshot else { return .noSnapshot }
        guard let entity else { return .notChosen }
        guard let project = snapshot.project(id: entity.id) else { return .unavailable(name: entity.name) }
        return .ready(project)
    }

    var project: ProjectWidgetProject? {
        if case .ready(let project) = self { return project }
        return nil
    }

    /// Where a tap goes: the project's home when there is one, the Home
    /// otherwise. Marked `source=widget`.
    var url: URL? {
        if let link = project?.deepLink.flatMap(URL.init(string:)) {
            return WidgetLinkSource.marked(link)
        }
        return URL(string: "stackconnect://home?\(WidgetLinkSource.queryItem)")
    }
}

// MARK: - Loader

/// Reads the snapshot the app writes (`ProjectWidgetSnapshotWriter`).
enum ProjectHomeScreenDataLoader {
    static func load() -> ProjectWidgetSnapshot? {
        let snapshot = ProjectWidgetSnapshotStore.load()
        if snapshot == nil {
            Log.print.info("[WidgetExtension] No project snapshot")
        }
        return snapshot
    }
}

// MARK: - Availability

/// Whether the widget gallery offers the project widget: only while the
/// `projects` flag is ON, as the app mirrored it (`SharedFeatureFlags`).
/// `WidgetBundleBuilder` takes no `if` besides `#available`, so the widget
/// stays in the bundle but supports no family while OFF.
enum ProjectHomeScreenWidgetAvailability {
    static func families(projectsEnabled: Bool) -> [WidgetFamily] {
        projectsEnabled ? [.systemSmall, .systemMedium] : []
    }
}
