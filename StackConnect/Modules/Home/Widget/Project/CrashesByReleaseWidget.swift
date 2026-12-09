import SwiftUI
import StackCore

/// Crashes by Release (project dashboards): the crash-free users of the
/// project's Firebase projects, with the store releases live in the period.
///
/// The Firebase layer (`AnalyticsDashboardService`, the widgets' snapshot)
/// reads crash-free users for the whole app over 30 days, not per version:
/// the widget shows that overall rate per Firebase project and marks the live
/// App Store and Google Play versions with the best known date (phased
/// release start, else the version's creation date; Google Play gives no
/// date). Numbers come from the snapshot the dashboard refreshes, so the
/// widget itself never calls the network.
@MainActor
final class CrashesByReleaseWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .crashesByRelease

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var projects: [CrashFreeProjectRow] = []
    @Published private(set) var markers: [ProjectReleaseMarker] = []
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable
    private let refresher: FirebaseAnalyticsWidgetRefreshing

    init(configuration: HomeWidgetConfiguration, storage: PersistentStorable, scope: WidgetScope, refresher: FirebaseAnalyticsWidgetRefreshing) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
        self.refresher = refresher
    }

    /// The Firebase projects shown (the dashboard refreshes their numbers).
    var targets: [HomeWidgetFirebaseTarget] {
        scope.firebaseTargets(knownNames: refresher.currentSnapshot()?.projectNames ?? [:])
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let snapshot = refresher.currentSnapshot()
        projects = CrashFreeProjectRow.build(targets: scope.firebaseTargets(knownNames: snapshot?.projectNames ?? [:]), snapshot: snapshot)
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope)
        let ids = Set(ProjectReleaseStatusBuilder.appStoreLiveRows(data.appStoreApps, accounts: data.accounts).compactMap(\.versionId))
        let dates = await ProjectWidgetDataLoader.appStoreVersionDates(ids: ids, storage: storage)
        markers = ProjectReleaseMarker.build(data, versionDates: dates)
    }

    func makeView() -> AnyView {
        AnyView(CrashesByReleaseWidgetView(widget: self))
    }
}

// MARK: - View

private struct CrashesByReleaseWidgetView: View {

    @ObservedObject var widget: CrashesByReleaseWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .crashesByRelease)
            if widget.projects.isEmpty {
                HomeWidgetEmptyRow(
                    icon: "flame",
                    text: String(localized: "Link a Firebase project to see crash-free users", comment: "Crashes by Release widget: the project links no Firebase project.")
                )
            } else {
                ForEach(widget.projects.prefix(isCompact ? 1 : 3)) { project in
                    buildProject(project)
                }
                buildMarkers()
                if !isCompact {
                    HomeWidgetFootnote(text: String(
                        localized: "Crash-free users over the last 30 days, all versions together: Firebase doesn't split them by version here.",
                        comment: "Crashes by Release widget footnote: the rate is not per version."
                    ))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildProject(_ project: CrashFreeProjectRow) -> some View {
        ProjectWidgetRowButton {
            coordinator.openAnalyticsDashboard(project.target)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Text(String(localized: "Crash-free users · last 30 days", comment: "Stability widget: what the percentage measures."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let rate = project.rate {
                    Text(FirebaseAnalyticsWidgetMetrics.formattedRate(rate))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(CrashFreeLevel(rate: rate).color)
                } else {
                    Text(verbatim: "–")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func buildMarkers() -> some View {
        if !widget.markers.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Live releases", comment: "Crashes by Release widget: the store versions on sale or published."))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(widget.markers.prefix(isCompact ? 2 : 6)) { marker in
                    HStack(spacing: 6) {
                        Image(systemName: "flag.fill")
                            .font(.caption2)
                            .foregroundStyle(marker.service.color)
                        Text(verbatim: marker.version)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                        if let platform = marker.platform {
                            StackPlatformGlyphView(platform: platform)
                        }
                        if !isCompact {
                            Text(marker.appName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let date = marker.date {
                            Text(date, format: .dateTime.month(.abbreviated).day().locale(.app))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
