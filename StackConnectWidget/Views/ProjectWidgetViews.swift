import SwiftUI
import WidgetKit
import StackCore

// Layouts of the project home-screen widget (flag `projects`), small and
// medium. They take the family, the state and the icon bytes as values, so
// the tests can render them outside WidgetKit.

/// One project: its tile and name, the versions in review / awaiting release
/// and the CI line; the medium family adds its store apps.
struct ProjectHomeScreenWidgetView: View {
    let family: WidgetFamily
    let state: ProjectHomeScreenWidgetState
    /// Icon bytes by icon URL (the App Group icon cache).
    var icons: [String: Data] = [:]

    /// The widget's tint while no project is shown.
    static let tint = Color.blue

    static var widgetName: String {
        String(localized: "Project", comment: "Widget name: one StackConnect project's status.")
    }

    static var summary: String {
        String(localized: "A project's releases in review and awaiting release, and its CI status.",
               comment: "Home-screen widget gallery: description of the project widget.")
    }

    var body: some View {
        Group {
            if let project = state.project {
                buildProject(project)
            } else {
                buildMessage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Project

    @ViewBuilder
    private func buildProject(_ project: ProjectWidgetProject) -> some View {
        if family == .systemMedium {
            HStack(alignment: .top, spacing: 12) {
                buildSummary(project)
                    .frame(maxWidth: .infinity, alignment: .leading)
                buildApps(project)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            buildSummary(project)
        }
    }

    private func buildSummary(_ project: ProjectWidgetProject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ProjectHomeScreenHeader(project: project)
            Spacer(minLength: 0)
            ProjectHomeScreenCountLine(
                count: project.inReviewCount,
                label: String(localized: "In Review"),
                color: .orange
            )
            ProjectHomeScreenCountLine(
                count: project.awaitingReleaseCount,
                label: String(localized: "Awaiting Release"),
                color: .green
            )
            if let ci = project.ci {
                ProjectHomeScreenCILine(ci: ci)
            }
        }
    }

    @ViewBuilder
    private func buildApps(_ project: ProjectWidgetProject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if project.apps.isEmpty {
                Spacer(minLength: 0)
                Text(String(localized: "No store apps linked", comment: "Project home-screen widget: the project links no App Store or Google Play app."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ForEach(project.apps.prefix(3)) { app in
                    ProjectHomeScreenAppRow(app: app, iconData: app.iconUrl.flatMap { icons[$0] })
                }
                if project.appCount > 3 {
                    Text(String(localized: "+\(project.appCount - 3) more", comment: "Project home-screen widget: store apps left out of the list."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Messages

    @ViewBuilder
    private func buildMessage() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.widgetName)
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(Self.tint)
                .lineLimit(1)
            switch state {
            case .noSnapshot:
                WidgetFirebaseMessage(icon: "square.grid.2x2", tint: Self.tint,
                                      text: String(localized: "Open StackConnect to set up your projects",
                                                   comment: "Project home-screen widget: the app lists no project yet (none created, or Projects is not available)."))
            case .notChosen:
                WidgetFirebaseMessage(icon: "hand.tap", tint: Self.tint,
                                      text: String(localized: "Edit the widget to choose a project",
                                                   comment: "Firebase Analytics home-screen widget: no project picked yet (long-press › Edit Widget)."))
            case .unavailable(let name):
                Text(name)
                    .font(.caption2)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                WidgetFirebaseMessage(icon: "questionmark.folder", tint: Self.tint,
                                      text: String(localized: "Project not available",
                                                   comment: "Firebase Analytics home-screen widget: the picked project is no longer in the app."))
            case .ready:
                EmptyView()
            }
        }
    }
}

// MARK: - Pieces

/// The project's tile (initials on its color) and name.
struct ProjectHomeScreenHeader: View {
    let project: ProjectWidgetProject

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 7)
                .fill(project.color.gradient)
                .frame(width: 28, height: 28)
                .overlay(
                    Text(project.initials)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                )
                .accessibilityHidden(true)
            Text(project.name)
                .font(.footnote)
                .fontWeight(.semibold)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
    }
}

/// "2 In Review": a count with its label, dimmed at zero.
struct ProjectHomeScreenCountLine: View {
    let count: Int
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Text(count, format: .number)
                .font(.subheadline)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(count > 0 ? color : .secondary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The CI line: the most urgent latest run of the project's repositories.
struct ProjectHomeScreenCILine: View {
    let ci: ProjectWidgetCI

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: ci.systemImage)
                .font(.caption2)
                .foregroundStyle(ci.statusColor.color)
            Text(ci.statusText.map { String(localized: "CI: \($0)", comment: "Project home-screen widget: the latest CI run status, e.g. CI: Passed.") }
                 ?? String(localized: "CI: no runs yet", comment: "Project home-screen widget: no CI run known for the project's repositories."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One store app: icon, name with its platform, version and state.
struct ProjectHomeScreenAppRow: View {
    let app: ProjectWidgetApp
    let iconData: Data?

    var body: some View {
        HStack(spacing: 8) {
            WidgetAppIcon(data: iconData, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(app.name)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let platform = app.platform {
                        WidgetPlatformGlyph(platform: platform)
                    }
                }
                if let status = app.statusText {
                    WidgetStatusLine(color: app.statusColor.color, text: status, detail: app.versionText)
                } else if let version = app.versionText {
                    Text(version)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Sample

extension ProjectHomeScreenWidgetState {
    /// The gallery preview.
    static let sample: ProjectHomeScreenWidgetState = .ready(ProjectWidgetProject(
        id: "sample",
        name: "Trailhead",
        initials: "TR",
        colorKey: "green",
        deepLink: nil,
        inReviewCount: 1,
        awaitingReleaseCount: 1,
        apps: [
            ProjectWidgetApp(id: "ios", name: "Trailhead", iconUrl: nil, platform: .iOS, versionText: "4.2.0",
                             statusText: String(localized: "Ready for Sale"), statusColor: .green),
            ProjectWidgetApp(id: "android", name: "Trailhead", iconUrl: nil, platform: .android, versionText: "4.2.0",
                             statusText: String(localized: "In Review"), statusColor: .orange)
        ],
        ci: ProjectWidgetCI(statusText: String(localized: "Passed", comment: "CI run status: succeeded."), statusColor: .green,
                            systemImage: "checkmark.circle.fill", repositoryCount: 1)
    ))
}
