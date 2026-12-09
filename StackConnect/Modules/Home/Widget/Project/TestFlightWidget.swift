import SwiftUI

/// One App Store app of the TestFlight widget.
struct TestFlightAppRow: Identifiable, Hashable {
    let app: AppModel
    let account: AccountModel?
    var state: ProjectWidgetRowState<TestFlightSummary>

    var id: String { "\(app.accountId).\(app.id)" }
}

/// TestFlight (project dashboards): for each of the project's App Store apps,
/// the latest build with its processing state, the beta groups and their
/// testers (`TestFlightSummaryFetching`: builds, beta groups and tester
/// counts, the TestFlight screen's calls). Cached answer first, the network
/// when it is older than `maxAge`.
@MainActor
final class TestFlightWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .testFlight
    static let maxAge: TimeInterval = 15 * 60

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var rows: [TestFlightAppRow] = []
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable
    private let service: any TestFlightSummaryFetching
    private let now: () -> Date

    init(
        configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        scope: WidgetScope,
        service: any TestFlightSummaryFetching,
        now: @escaping () -> Date = Date.init
    ) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
        self.service = service
        self.now = now
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: scope)
        rows = data.appStoreApps.map { TestFlightAppRow(app: $0, account: data.accounts[$0.accountId], state: .loading) }
        let cache = ProjectWidgetCache<TestFlightSummary>(storage: storage)
        for row in rows {
            guard let account = row.account else {
                update(row.id, to: .failed(.noCredentials))
                continue
            }
            await ProjectWidgetCachedFetch.load(
                cache: cache,
                key: Self.cacheKey(row.app),
                accountId: row.app.accountId,
                maxAge: Self.maxAge,
                now: now(),
                update: { update(row.id, to: $0) },
                fetch: { try await service.summary(appId: row.app.id, account: account) }
            )
        }
    }

    static func cacheKey(_ app: AppModel) -> String {
        "testflight.\(app.accountId).\(app.id)"
    }

    private func update(_ id: String, to state: ProjectWidgetRowState<TestFlightSummary>) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].state = state
    }

    func makeView() -> AnyView {
        AnyView(TestFlightWidgetView(widget: self))
    }
}

// MARK: - View

private struct TestFlightWidgetView: View {

    @ObservedObject var widget: TestFlightWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .testFlight)
            if widget.rows.isEmpty {
                HomeWidgetEmptyRow(
                    icon: "app.dashed",
                    text: String(localized: "No App Store app linked", comment: "Downloads / TestFlight widgets: the project links no App Store app.")
                )
            } else {
                ForEach(widget.rows.prefix(isCompact ? 2 : .max)) { row in
                    buildRow(row)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildRow(_ row: TestFlightAppRow) -> some View {
        ProjectWidgetRowButton {
            guard let account = row.account else { return }
            if !isCompact, let build = row.state.value?.latestBuild {
                coordinator.navigateToBuildDetail(build: build, appId: row.app.id, account: account)
            } else {
                coordinator.navigateToTestFlight(appId: row.app.id, account: account)
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                HomeAppIconView(url: row.app.iconUrl.flatMap(URL.init(string:)), size: isCompact ? 24 : 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.app.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    buildDetail(row.state)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func buildDetail(_ state: ProjectWidgetRowState<TestFlightSummary>) -> some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .failed(let failure):
            Text(failure.message)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .loaded(let summary, _):
            if let build = summary.latestBuild {
                StackStatusLine(color: build.processingStateColor.color, text: build.processingStateLabel, detail: build.spacedDisplayVersion)
                if !isCompact, let uploaded = build.uploadedDate {
                    Text(String(localized: "Build uploaded \(uploaded.formatted(.relative(presentation: .named).locale(.app)))", comment: "Release timeline and TestFlight widget: when a build was uploaded (relative date, e.g. \"2 days ago\")."))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text(String(localized: "No builds yet", comment: "TestFlight widget: the app has no build uploaded."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(Self.groupsText(summary))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    static func groupsText(_ summary: TestFlightSummary) -> String {
        summary.groupsText
    }
}

extension TestFlightSummary {
    /// "2 beta groups · 24 testers" (the widget, the delivery tracker).
    var groupsText: String {
        let groups = String(localized: "\(groupCount) beta groups", comment: "TestFlight widget: how many beta groups the app has.")
        guard let testers = testerCount else { return groups }
        let testerText = String(localized: "\(testers) testers", comment: "TestFlight widget: testers summed over the beta groups.")
        return "\(groups) · \(testerText)"
    }
}
