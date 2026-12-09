import SwiftUI
import StackCore

/// The service badge of a release timeline row.
enum ProjectReleaseEventBadge: Hashable, Sendable {
    case appStore
    case testFlight
    case googlePlay
    case firebase
    /// Phase 5: tags, commits and pull requests of a code host.
    case repository(CodeHostKind)

    var displayName: String {
        switch self {
        case .appStore:   return ProjectLinkService.appStore.displayName
        case .testFlight: return String(localized: "TestFlight", comment: "Widget name (project dashboard): the latest build and testers of the project's App Store apps.")
        case .googlePlay: return ProjectLinkService.googlePlay.displayName
        case .firebase:   return ProjectLinkService.firebase.displayName
        case .repository(let host): return ProjectLinkService.repository(host).displayName
        }
    }

    var systemImage: String {
        switch self {
        case .appStore:   return ProjectLinkService.appStore.systemImage
        case .testFlight: return "airplane"
        case .googlePlay: return ProjectLinkService.googlePlay.systemImage
        case .firebase:   return "slider.horizontal.3"
        case .repository(let host): return ProjectLinkService.repository(host).systemImage
        }
    }

    var color: Color {
        switch self {
        case .appStore:   return ProjectLinkService.appStore.color
        case .testFlight: return .cyan
        case .googlePlay: return ProjectLinkService.googlePlay.color
        case .firebase:   return .orange
        case .repository(let host): return ProjectLinkService.repository(host).color
        }
    }
}

/// What an event's date means: shown with it ("Uploaded 2 days ago").
enum ProjectReleaseEventDateKind: Hashable, Sendable {
    /// An App Store version was created.
    case created
    /// A build was uploaded.
    case uploaded
    /// A phased release started.
    case started
    /// A Remote Config template was published.
    case published
    /// The state was read then (Google Play lists no dates).
    case asOf
    /// A repository tag (dated by its commit when the host gives no date).
    case tagged
    /// Commits and merged pull requests of a repository.
    case committed
}

/// Where a timeline row leads: the existing screen of the item.
enum ProjectReleaseEventTarget: Hashable {
    case appStoreVersion(AppStoreVersionModel, accountId: String)
    case build(BuildModel, appId: String, accountId: String)
    /// The release's detail when the tracks cache holds it, else the app's tracks.
    case googlePlayRelease(app: GooglePlayAppItem, accountId: String, track: String, release: GooglePlayReleaseModel?)
    case remoteConfig(projectId: String, displayName: String, accountId: String)
    /// A page on the host's website (a code host's tag, comparison or pull
    /// request), opened in the browser.
    case webURL(URL)
}

/// One event of a project's release timeline (plan `projects.md` §7).
struct ProjectReleaseEvent: Identifiable, Hashable {
    let id: String
    let badge: ProjectReleaseEventBadge
    /// The version string the event belongs to, as the service names it;
    /// `nil` for events matched to a version by time (builds without a
    /// version, Remote Config publishes).
    let version: String?
    let title: String
    let detail: String?
    let date: Date?
    let dateKind: ProjectReleaseEventDateKind
    let statusColor: DashboardStatusColor
    let target: ProjectReleaseEventTarget?

    init(
        id: String,
        badge: ProjectReleaseEventBadge,
        version: String?,
        title: String,
        detail: String? = nil,
        date: Date?,
        dateKind: ProjectReleaseEventDateKind,
        statusColor: DashboardStatusColor = .gray,
        target: ProjectReleaseEventTarget? = nil
    ) {
        self.id = id
        self.badge = badge
        self.version = version
        self.title = title
        self.detail = detail
        self.date = date
        self.dateKind = dateKind
        self.statusColor = statusColor
        self.target = target
    }

    /// The matching key of `version` (`ProjectVersionString.normalized`).
    var versionKey: String? { ProjectVersionString.normalized(version) }
}

/// One version of the timeline's picker.
struct ProjectReleaseVersion: Identifiable, Hashable {
    /// `ProjectVersionString.normalized`: "2.6" for "2.6.0".
    let key: String
    /// The longest spelling the services use ("2.6.0" over "2.6").
    let display: String

    var id: String { key }
}

// MARK: - Builder

/// Merges the events of a project's links into a timeline per version
/// (plan `projects.md` §7). Pure.
///
/// - Versions match by their normalized string ("2.6" is "2.6.0"), across
///   every app and store of the project.
/// - An event without a version is attached by time: to the version whose
///   window holds its date. A version's window opens at its first dated
///   event and closes when the next version's opens. An event before every
///   window, or without a date, is left out.
/// - Each version's events are listed newest first; undated ones last.
enum ProjectReleaseTimelineBuilder {

    /// The versions found, newest first.
    static func versions(in events: [ProjectReleaseEvent]) -> [ProjectReleaseVersion] {
        var spellings: [String: String] = [:]
        for event in events {
            guard let key = event.versionKey, let raw = event.version?.trimmingCharacters(in: .whitespaces) else { continue }
            let display = Self.displayForm(raw)
            if let current = spellings[key], current.count >= display.count { continue }
            spellings[key] = display
        }
        return spellings
            .map { ProjectReleaseVersion(key: $0.key, display: $0.value) }
            .sorted { ProjectVersionString.isNewer($0.key, than: $1.key) }
    }

    /// The events of the version `key` (its own and those attached by time),
    /// newest first.
    static func timeline(for key: String, in events: [ProjectReleaseEvent]) -> [ProjectReleaseEvent] {
        let windows = Self.windows(in: events)
        let matching = events.filter { event in
            if let eventKey = event.versionKey { return eventKey == key }
            guard let date = event.date else { return false }
            return windows.last { $0.start <= date }?.key == key
        }
        return sortedNewestFirst(matching)
    }

    static func sortedNewestFirst(_ events: [ProjectReleaseEvent]) -> [ProjectReleaseEvent] {
        events.sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil):                 return true
            case (nil, _?):                 return false
            default:                        return lhs.id < rhs.id
            }
        }
    }

    /// Each version's first dated event, oldest first.
    private static func windows(in events: [ProjectReleaseEvent]) -> [(key: String, start: Date)] {
        var starts: [String: Date] = [:]
        for event in events {
            guard let key = event.versionKey, let date = event.date else { continue }
            starts[key] = min(starts[key] ?? date, date)
        }
        return starts.map { (key: $0.key, start: $0.value) }.sorted { $0.start < $1.start }
    }

    /// The version as shown: without a trailing " (build)".
    private static func displayForm(_ raw: String) -> String {
        guard let parenthesis = raw.firstIndex(of: "("), parenthesis != raw.startIndex else { return raw }
        return String(raw[..<parenthesis]).trimmingCharacters(in: .whitespaces)
    }
}
