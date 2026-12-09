import SwiftUI

/// One App Store app of the Downloads widget.
struct DownloadsAppRow: Identifiable, Hashable {
    let app: AppModel
    let account: AccountModel?
    var state: ProjectWidgetRowState<AppStoreDownloadsResult>

    var id: String { "\(app.accountId).\(app.id)" }

    var units: Int? {
        if case .units(let units, _) = state.value { return units }
        return nil
    }
}

/// Downloads (project dashboards): App Store first-time downloads of the
/// project's App Store apps over the latest weekly (7 days) or monthly (30
/// days) App Store Connect analytics report — the same Analytics Reports
/// API as Analytics → Reports. Loaded lazily per app (cached answer first,
/// the network when it is older than `maxAge`).
@MainActor
final class DownloadsWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .downloads
    /// Apple produces these reports once a day at most.
    static let maxAge: TimeInterval = 6 * 60 * 60

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var period: ProjectDownloadsPeriod = .week
    @Published private(set) var rows: [DownloadsAppRow] = []
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable
    private let service: any AppStoreDownloadsFetching
    private let now: () -> Date

    init(
        configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        scope: WidgetScope,
        service: any AppStoreDownloadsFetching,
        now: @escaping () -> Date = Date.init
    ) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
        self.service = service
        self.now = now
    }

    /// The units of the apps that have them; `nil` while none has.
    var total: Int? {
        let units = rows.compactMap(\.units)
        return units.isEmpty ? nil : units.reduce(0, +)
    }

    func select(_ period: ProjectDownloadsPeriod) async {
        guard period != self.period else { return }
        self.period = period
        await load()
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope)
        let period = self.period
        rows = data.appStoreApps.map { DownloadsAppRow(app: $0, account: data.accounts[$0.accountId], state: .loading) }
        let cache = ProjectWidgetCache<AppStoreDownloadsResult>(storage: storage)
        for row in rows {
            guard let account = row.account else {
                update(row.id, period: period, to: .failed(.noCredentials))
                continue
            }
            await ProjectWidgetCachedFetch.load(
                cache: cache,
                key: Self.cacheKey(row.app, period: period),
                accountId: row.app.accountId,
                maxAge: Self.maxAge,
                now: now(),
                update: { update(row.id, period: period, to: $0) },
                fetch: { try await service.downloads(appId: row.app.id, account: account, period: period) }
            )
        }
    }

    static func cacheKey(_ app: AppModel, period: ProjectDownloadsPeriod) -> String {
        "downloads.\(app.accountId).\(app.id).\(period.rawValue)"
    }

    /// Ignores answers of a period the user switched away from.
    private func update(_ id: String, period: ProjectDownloadsPeriod, to state: ProjectWidgetRowState<AppStoreDownloadsResult>) {
        guard period == self.period, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].state = state
    }

    func makeView() -> AnyView {
        AnyView(DownloadsWidgetView(widget: self))
    }
}

// MARK: - View

private struct DownloadsWidgetView: View {

    @ObservedObject var widget: DownloadsWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .downloads)
            Picker(
                String(localized: "Period", comment: "Downloads widget: accessibility label of the 7 / 30 days switch."),
                selection: Binding(get: { widget.period }, set: { period in Task { await widget.select(period) } })
            ) {
                ForEach(ProjectDownloadsPeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("projectWidget.downloads.period")

            if widget.rows.isEmpty {
                HomeWidgetEmptyRow(
                    icon: "app.dashed",
                    text: String(localized: "No App Store app linked", comment: "Downloads / TestFlight widgets: the project links no App Store app.")
                )
            } else {
                buildTotal()
                if !isCompact {
                    ForEach(widget.rows) { row in
                        buildRow(row)
                    }
                    HomeWidgetFootnote(text: String(
                        localized: "First-time downloads from App Store Connect analytics reports (the latest weekly or monthly report).",
                        comment: "Downloads widget footnote: where the numbers come from."
                    ))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildTotal() -> some View {
        if let total = widget.total {
            VStack(alignment: .leading, spacing: 2) {
                Text(total.formatted())
                    .font(isCompact ? .title2.weight(.bold) : .largeTitle.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(String(localized: "First-time downloads", comment: "Downloads widget: caption under the total."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if widget.rows.contains(where: { $0.state == .loading }) {
            ProjectWidgetLoadingRow()
        } else if isCompact {
            Text(String(localized: "Not available yet", comment: "Downloads widget: App Store Connect hasn't produced the report yet."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func buildRow(_ row: DownloadsAppRow) -> some View {
        ProjectWidgetRowButton {
            guard let account = row.account else { return }
            coordinator.navigateToAnalyticsReports(appId: row.app.id, appName: row.app.name, account: account)
        } label: {
            HStack(spacing: 10) {
                HomeAppIconView(url: row.app.iconUrl.flatMap(URL.init(string:)), size: 28)
                Text(row.app.name)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 0)
                buildValue(row.state)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func buildValue(_ state: ProjectWidgetRowState<AppStoreDownloadsResult>) -> some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .failed(let failure):
            Text(failure.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .loaded(let result, _):
            switch result {
            case .units(let units, _):
                Text(units.formatted())
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            case .reportsNotEnabled:
                Text(String(localized: "Reports not enabled", comment: "Downloads widget: the app's analytics reports were never requested."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .awaitingData:
                Text(String(localized: "Not available yet", comment: "Downloads widget: App Store Connect hasn't produced the report yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
