import SwiftUI

/// Google Play Tracks (project dashboards): each of the project's Play apps
/// with its tracks, the headline release of each and its staged rollout.
/// Reads the release summaries (refreshed by every sync) and the tracks cache
/// (as fresh as the last time Tracks was opened) — never opens a Play edit.
@MainActor
final class PlayTracksWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .playTracks

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var apps: [PlayTracksApp] = []
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable

    init(configuration: HomeWidgetConfiguration, storage: PersistentStorable, scope: WidgetScope) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        apps = PlayTracksApp.build(await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope).googlePlay)
    }

    func makeView() -> AnyView {
        AnyView(PlayTracksWidgetView(widget: self))
    }
}

// MARK: - View

private struct PlayTracksWidgetView: View {

    @ObservedObject var widget: PlayTracksWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var isCompact: Bool { widget.configuration.size == .compact }
    /// Compact: the first two tracks of each app.
    private var rowLimit: Int { isCompact ? 2 : .max }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .playTracks)
            if widget.apps.allSatisfy(\.rows.isEmpty) {
                HomeWidgetEmptyRow(
                    icon: "clock.arrow.circlepath",
                    text: String(localized: "Tracks will appear after the next sync", comment: "Google Play Tracks widget: no release synced yet for the project's Play apps.")
                )
            } else {
                ForEach(widget.apps.filter { !$0.rows.isEmpty }) { app in
                    buildApp(app)
                }
                if !isCompact, let asOf = widget.apps.compactMap(\.rolloutAsOf).max(), widget.apps.contains(where: \.hasRollout) {
                    HomeWidgetFootnote(text: String(
                        localized: "Rollout as of \(asOf.formatted(.dateTime.month(.abbreviated).day().locale(.app)))",
                        comment: "Caption under a Google Play staged rollout bar on the Home: when the percentage was last read."
                    ))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildApp(_ app: PlayTracksApp) -> some View {
        ProjectWidgetRowButton {
            guard case .googlePlay(let item) = app.target, let account = app.account else {
                coordinator.open(app.target, accountId: app.accountId, account: app.account)
                return
            }
            coordinator.navigateToGooglePlayTracks(item, account: account)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HomeAppIconView(url: app.iconURL, size: 24)
                    Text(app.appName)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                ForEach(app.rows.prefix(rowLimit)) { row in
                    buildTrack(row)
                }
            }
        }
    }

    private func buildTrack(_ row: ProjectReleaseStatusRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(row.trackName ?? "")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                StackStatusLine(color: row.statusColor.color, text: row.statusText, detail: row.version)
            }
            if let rollout = row.rollout {
                ProgressView(value: rollout)
                    .tint(row.isHalted ? .orange : .blue)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
