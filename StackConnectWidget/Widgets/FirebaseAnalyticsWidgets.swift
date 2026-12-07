import WidgetKit
import SwiftUI
import StackCore

// MARK: - Entry

struct FirebaseAnalyticsEntry: TimelineEntry {
    let date: Date
    let state: FirebaseAnalyticsWidgetState
}

// MARK: - Provider
//
// Shared by the three Firebase Analytics widgets: each timeline reads the
// snapshot the app wrote and asks to be refreshed in ~30 minutes. The app
// also reloads these timelines right after writing a new snapshot.

struct FirebaseAnalyticsProvider: AppIntentTimelineProvider {

    func placeholder(in context: Context) -> FirebaseAnalyticsEntry {
        FirebaseAnalyticsEntry(date: .now, state: .sample)
    }

    func snapshot(for configuration: FirebaseProjectWidgetIntent, in context: Context) async -> FirebaseAnalyticsEntry {
        if context.isPreview {
            return FirebaseAnalyticsEntry(date: .now, state: .sample)
        }
        return entry(for: configuration)
    }

    func timeline(for configuration: FirebaseProjectWidgetIntent, in context: Context) async -> Timeline<FirebaseAnalyticsEntry> {
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? Date().addingTimeInterval(30 * 60)
        return Timeline(entries: [entry(for: configuration)], policy: .after(nextRefresh))
    }

    private func entry(for configuration: FirebaseProjectWidgetIntent) -> FirebaseAnalyticsEntry {
        let state = FirebaseAnalyticsWidgetState.resolve(snapshot: FirebaseAnalyticsWidgetDataLoader.load(), entity: configuration.project)
        return FirebaseAnalyticsEntry(date: .now, state: state)
    }
}

// MARK: - Widgets

private struct FirebaseAnalyticsWidgetContent: View {
    let metric: FirebaseWidgetMetric
    let entry: FirebaseAnalyticsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        FirebaseAnalyticsWidgetView(metric: metric, family: family, state: entry.state)
            .widgetURL(entry.state.url)
            .containerBackground(.background, for: .widget)
    }
}

struct FirebaseRealtimeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: FirebaseAnalyticsWidgetKinds.realtime, intent: FirebaseProjectWidgetIntent.self, provider: FirebaseAnalyticsProvider()) { entry in
            FirebaseAnalyticsWidgetContent(metric: .realtime, entry: entry)
        }
        .configurationDisplayName(FirebaseWidgetMetric.realtime.title)
        .description(FirebaseWidgetMetric.realtime.summary)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct FirebaseActiveUsersWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: FirebaseAnalyticsWidgetKinds.activeUsers, intent: FirebaseProjectWidgetIntent.self, provider: FirebaseAnalyticsProvider()) { entry in
            FirebaseAnalyticsWidgetContent(metric: .activeUsers, entry: entry)
        }
        .configurationDisplayName(FirebaseWidgetMetric.activeUsers.title)
        .description(FirebaseWidgetMetric.activeUsers.summary)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct FirebaseStabilityWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: FirebaseAnalyticsWidgetKinds.stability, intent: FirebaseProjectWidgetIntent.self, provider: FirebaseAnalyticsProvider()) { entry in
            FirebaseAnalyticsWidgetContent(metric: .stability, entry: entry)
        }
        .configurationDisplayName(FirebaseWidgetMetric.stability.title)
        .description(FirebaseWidgetMetric.stability.summary)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Previews

#Preview("Realtime", as: .systemSmall) {
    FirebaseRealtimeWidget()
} timeline: {
    FirebaseAnalyticsEntry(date: .now, state: .sample)
}

#Preview("Active Users", as: .systemMedium) {
    FirebaseActiveUsersWidget()
} timeline: {
    FirebaseAnalyticsEntry(date: .now, state: .sample)
}

#Preview("Stability", as: .systemSmall) {
    FirebaseStabilityWidget()
} timeline: {
    FirebaseAnalyticsEntry(date: .now, state: .sample)
}
