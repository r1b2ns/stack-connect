import SwiftUI

/// Current Release (project dashboards, plan `projects.md` §5): the newest
/// version across the project's App Store and Google Play apps, and each
/// platform's state: App Store version state per platform
/// (`AppModel.platformVersions`), Google Play production release with its
/// rollout (release summaries and tracks caches). Stored data only.
@MainActor
final class CurrentReleaseWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .currentRelease

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var summary: CurrentReleaseSummary = .empty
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
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope)
        summary = CurrentReleaseSummary.build(data)
    }

    func makeView() -> AnyView {
        AnyView(CurrentReleaseWidgetView(widget: self))
    }
}

// MARK: - View

private struct CurrentReleaseWidgetView: View {

    @ObservedObject var widget: CurrentReleaseWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var summary: CurrentReleaseSummary { widget.summary }
    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .currentRelease)
            if summary.rows.isEmpty {
                HomeWidgetEmptyRow(
                    icon: "shippingbox",
                    text: String(localized: "No store versions yet", comment: "Current Release widget: the project's store apps have no version synced yet.")
                )
            } else {
                buildHeadline()
                if isCompact {
                    buildCompactLines()
                } else {
                    buildRows()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildHeadline() -> some View {
        if let version = summary.latestVersion {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: version)
                    .font(isCompact ? .title2.weight(.bold) : .largeTitle.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(String(localized: "Latest version", comment: "Current Release widget: caption under the newest version across the project's stores."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func buildCompactLines() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(summary.rows.prefix(4)) { row in
                ProjectReleaseStatusCompactLine(row: row, showsVersion: !row.shows(version: summary.latestVersion))
            }
            if summary.rows.count > 4 {
                Text(String(localized: "+\(summary.rows.count - 4) more", comment: "Project widgets: how many more rows a compact widget hides."))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func buildRows() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(summary.rows) { row in
                ProjectWidgetRowButton {
                    coordinator.open(row.target, accountId: row.accountId, account: row.account)
                } label: {
                    ProjectReleaseStatusRowView(row: row)
                }
            }
        }
    }
}
