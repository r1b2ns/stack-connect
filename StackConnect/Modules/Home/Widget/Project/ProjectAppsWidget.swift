import SwiftUI

/// Project Apps (project dashboards, expanded only): one row per linked
/// store app with its platforms, current version and status, the
/// white-label overview. Stored data only.
@MainActor
final class ProjectAppsWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .projectApps

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var rows: [ProjectAppRow] = []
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
        rows = ProjectAppRow.build(await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope))
    }

    func makeView() -> AnyView {
        AnyView(ProjectAppsWidgetView(widget: self))
    }
}

// MARK: - View

private struct ProjectAppsWidgetView: View {

    @ObservedObject var widget: ProjectAppsWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .projectApps, count: widget.rows.count)
            if widget.rows.isEmpty {
                HomeWidgetEmptyRow(
                    icon: "square.grid.2x2",
                    text: String(localized: "No store apps linked", comment: "Project Apps widget: the project links no App Store or Google Play app.")
                )
            } else {
                ForEach(Array(widget.rows.enumerated()), id: \.element.id) { index, row in
                    ProjectWidgetRowButton {
                        coordinator.open(row.target, accountId: row.accountId, account: row.account)
                    } label: {
                        buildRow(row)
                    }
                    if index < widget.rows.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildRow(_ row: ProjectAppRow) -> some View {
        HStack(spacing: 12) {
            HomeAppIconView(url: row.iconURL, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.appName)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    ForEach(row.platforms, id: \.self) { platform in
                        StackPlatformGlyphView(platform: platform)
                    }
                    if let version = row.version {
                        Text(verbatim: version)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 8)
            if let status = row.statusText {
                StackCapsuleBadge(title: status, color: row.statusColor.color)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
