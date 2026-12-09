import WidgetKit
import SwiftUI
import StackCore

// MARK: - Entry

struct ProjectHomeScreenEntry: TimelineEntry {
    let date: Date
    let state: ProjectHomeScreenWidgetState
    var icons: [String: Data] = [:]
}

// MARK: - Provider
//
// Reads the snapshot the app wrote and asks to be refreshed in ~30 minutes.
// The app also reloads this timeline right after writing a new snapshot
// (after each sync and each project change).

struct ProjectHomeScreenProvider: AppIntentTimelineProvider {

    func placeholder(in context: Context) -> ProjectHomeScreenEntry {
        ProjectHomeScreenEntry(date: .now, state: .sample)
    }

    func snapshot(for configuration: ProjectHomeScreenWidgetIntent, in context: Context) async -> ProjectHomeScreenEntry {
        if context.isPreview {
            return ProjectHomeScreenEntry(date: .now, state: .sample)
        }
        return entry(for: configuration)
    }

    func timeline(for configuration: ProjectHomeScreenWidgetIntent, in context: Context) async -> Timeline<ProjectHomeScreenEntry> {
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? Date().addingTimeInterval(30 * 60)
        return Timeline(entries: [entry(for: configuration)], policy: .after(nextRefresh))
    }

    private func entry(for configuration: ProjectHomeScreenWidgetIntent) -> ProjectHomeScreenEntry {
        let snapshot = ProjectHomeScreenDataLoader.load()
        let state = ProjectHomeScreenWidgetState.resolve(snapshot: snapshot, entity: configuration.project)
        var icons: [String: Data] = [:]
        for url in Set(state.project?.apps.compactMap(\.iconUrl) ?? []) {
            icons[url] = WidgetIconCache.iconData(forIconURL: url)
        }
        return ProjectHomeScreenEntry(date: .now, state: state, icons: icons)
    }
}

// MARK: - Widget

/// One project (flag `projects`): picked in the widget's configuration from
/// the app's snapshot; tapping opens the project's home.
///
/// With the flag OFF (as the app mirrored it, `SharedFeatureFlags`) it
/// supports no family, so the widget gallery doesn't offer it:
/// `WidgetBundleBuilder` takes no `if` other than `#available`, so the widget
/// can't be left out of the bundle itself.
struct ProjectHomeScreenWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: ProjectWidgetKinds.project, intent: ProjectHomeScreenWidgetIntent.self, provider: ProjectHomeScreenProvider()) { entry in
            ProjectHomeScreenWidgetContent(entry: entry)
        }
        .configurationDisplayName(ProjectHomeScreenWidgetView.widgetName)
        .description(ProjectHomeScreenWidgetView.summary)
        .supportedFamilies(ProjectHomeScreenWidgetAvailability.families(projectsEnabled: SharedFeatureFlags.isProjectsEnabled()))
    }
}

private struct ProjectHomeScreenWidgetContent: View {
    let entry: ProjectHomeScreenEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        ProjectHomeScreenWidgetView(family: family, state: entry.state, icons: entry.icons)
            .widgetURL(entry.state.url)
            .containerBackground(.background, for: .widget)
    }
}

// MARK: - Previews

#Preview("Project", as: .systemSmall) {
    ProjectHomeScreenWidget()
} timeline: {
    ProjectHomeScreenEntry(date: .now, state: .sample)
}

#Preview("Project", as: .systemMedium) {
    ProjectHomeScreenWidget()
} timeline: {
    ProjectHomeScreenEntry(date: .now, state: .sample)
}
