import Foundation
import SwiftUI

/// What the project home-screen widget draws (flag `projects`, plan
/// `projects.md` §9 phase 6): one entry per project, with a compact status
/// built by the app from stored data (no network).
///
/// The app writes it (`ProjectWidgetSnapshotWriter`) after each sync, with the
/// dashboard snapshot, and whenever projects change; with the flag OFF it
/// deletes the file, so the widget's configuration lists nothing. The
/// extension only reads it.
public struct ProjectWidgetSnapshot: Codable, Equatable, Sendable {
    /// Bumped when the format changes incompatibly; an older file is ignored.
    public static let currentVersion = 1

    public var version: Int
    public var generatedAt: Date
    /// Every project, in the projects list's order.
    public var projects: [ProjectWidgetProject]

    public init(generatedAt: Date, projects: [ProjectWidgetProject]) {
        self.version = Self.currentVersion
        self.generatedAt = generatedAt
        self.projects = projects
    }

    public func project(id: String) -> ProjectWidgetProject? {
        projects.first { $0.id == id }
    }
}

/// One project: identity and status summary.
public struct ProjectWidgetProject: Codable, Hashable, Sendable, Identifiable {
    /// The project's UUID string: stable, the widget configuration stores it.
    public var id: String
    public var name: String
    /// Up to two letters, drawn on `colorKey`'s color.
    public var initials: String
    /// The project's palette key (`ProjectWidgetColor`).
    public var colorKey: String
    /// `stackconnect://project/{uuid}`, built by the app.
    public var deepLink: String?
    /// Store versions of the project's apps waiting on review.
    public var inReviewCount: Int
    /// Store versions approved and not released yet, or rolling out.
    public var awaitingReleaseCount: Int
    /// The first store apps (capped by the writer), App Store first.
    public var apps: [ProjectWidgetApp]
    /// Every store app of the project (for "+N more").
    public var appCount: Int
    /// The most urgent latest CI run of the linked repositories; `nil`
    /// without a repository.
    public var ci: ProjectWidgetCI?

    public init(
        id: String,
        name: String,
        initials: String,
        colorKey: String,
        deepLink: String?,
        inReviewCount: Int,
        awaitingReleaseCount: Int,
        apps: [ProjectWidgetApp],
        appCount: Int? = nil,
        ci: ProjectWidgetCI?
    ) {
        self.id = id
        self.name = name
        self.initials = initials
        self.colorKey = colorKey
        self.deepLink = deepLink
        self.inReviewCount = inReviewCount
        self.awaitingReleaseCount = awaitingReleaseCount
        self.apps = apps
        self.appCount = appCount ?? apps.count
        self.ci = ci
    }

    public var color: Color { ProjectWidgetColor.color(forKey: colorKey) }
}

/// One store app of a project: its latest version and state.
public struct ProjectWidgetApp: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var iconUrl: String?
    public var platform: DashboardPlatform?
    public var versionText: String?
    /// Already localized by the app ("Ready for Sale", "Production · Completed").
    public var statusText: String?
    public var statusColor: DashboardStatusColor

    public init(
        id: String,
        name: String,
        iconUrl: String?,
        platform: DashboardPlatform?,
        versionText: String?,
        statusText: String?,
        statusColor: DashboardStatusColor
    ) {
        self.id = id
        self.name = name
        self.iconUrl = iconUrl
        self.platform = platform
        self.versionText = versionText
        self.statusText = statusText
        self.statusColor = statusColor
    }
}

/// The CI line of a project: its repositories' most urgent latest run.
public struct ProjectWidgetCI: Codable, Hashable, Sendable {
    /// Already localized by the app ("Passed", "Failed"); `nil` while no run
    /// is known.
    public var statusText: String?
    public var statusColor: DashboardStatusColor
    /// An SF Symbol for the status.
    public var systemImage: String
    public var repositoryCount: Int

    public init(statusText: String?, statusColor: DashboardStatusColor, systemImage: String, repositoryCount: Int) {
        self.statusText = statusText
        self.statusColor = statusColor
        self.systemImage = systemImage
        self.repositoryCount = repositoryCount
    }
}

/// The project palette as the extension draws it. Keys are the app's
/// `ProjectColor` raw values; an unknown key draws blue, like the app.
public enum ProjectWidgetColor {
    public static func color(forKey key: String) -> Color {
        switch key {
        case "indigo": return .indigo
        case "purple": return .purple
        case "pink":   return .pink
        case "red":    return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green":  return .green
        case "teal":   return .teal
        case "gray":   return .gray
        default:       return .blue
        }
    }
}

// MARK: - WidgetKit kind

public enum ProjectWidgetKinds {
    /// The `kind` of the project home-screen widget, shared so the app reloads
    /// exactly its timelines after writing the snapshot.
    public static let project = "StackConnectProjectWidget"
}

// MARK: - Store

/// The snapshot file, `ProjectWidgets.json` in the App Group container, next
/// to `WidgetDashboard.json`; the DEBUG fake data mode can move it out of the
/// App Group like the others.
public enum ProjectWidgetSnapshotStore {

    public static let fileName = "ProjectWidgets.json"

    /// Replaces the App Group location (set once at launch by the DEBUG fake
    /// data mode, like `WidgetDashboardSnapshotStore.directoryOverride`).
    nonisolated(unsafe) public static var directoryOverride: URL?

    public static func fileURL() -> URL? {
        if let directoryOverride {
            try? FileManager.default.createDirectory(at: directoryOverride, withIntermediateDirectories: true)
            return directoryOverride.appendingPathComponent(fileName)
        }
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent(fileName)
    }

    public static func save(_ snapshot: ProjectWidgetSnapshot, to url: URL? = fileURL()) throws {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    /// Whether a snapshot file is there (readable or not).
    public static func hasSnapshotFile(at url: URL? = fileURL()) -> Bool {
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Deletes the file (flag OFF: the widget lists no project). No file is
    /// not an error.
    public static func remove(at url: URL? = fileURL()) {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// `nil` when there is no snapshot (never written, or the flag is OFF)
    /// or it can't be read (another format).
    public static func load(from url: URL? = fileURL()) -> ProjectWidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let snapshot = try? decoder.decode(ProjectWidgetSnapshot.self, from: data),
              snapshot.version == ProjectWidgetSnapshot.currentVersion else { return nil }
        return snapshot
    }
}
