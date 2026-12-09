import SwiftUI

/// One Firebase project of the Remote Config widget.
struct RemoteConfigProjectRow: Identifiable, Hashable {
    let target: HomeWidgetFirebaseTarget
    let account: AccountModel?
    var state: ProjectWidgetRowState<RemoteConfigSummary>

    var id: String { target.id }
}

/// Remote Config (project dashboards): for each of the project's Firebase
/// projects, when the template was last published (and by whom), its
/// version and its number of parameters and conditions
/// (`RemoteConfigSummaryFetching`: the Remote Config screen's template read).
/// Cached answer first, the network when it is older than `maxAge`.
@MainActor
final class RemoteConfigWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .remoteConfig
    static let maxAge: TimeInterval = 15 * 60

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var rows: [RemoteConfigProjectRow] = []
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable
    private let refresher: FirebaseAnalyticsWidgetRefreshing
    private let service: any RemoteConfigSummaryFetching
    private let now: () -> Date

    init(
        configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        scope: WidgetScope,
        refresher: FirebaseAnalyticsWidgetRefreshing,
        service: any RemoteConfigSummaryFetching,
        now: @escaping () -> Date = Date.init
    ) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
        self.refresher = refresher
        self.service = service
        self.now = now
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let targets = scope.firebaseTargets(knownNames: refresher.currentSnapshot()?.projectNames ?? [:])
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        rows = targets.map { target in
            let account = accounts[target.accountId].flatMap { $0.providerType == .firebase ? $0 : nil }
            return RemoteConfigProjectRow(target: target, account: account, state: .loading)
        }
        let cache = ProjectWidgetCache<RemoteConfigSummary>(storage: storage)
        for row in rows {
            guard let account = row.account else {
                update(row.id, to: .failed(.noCredentials))
                continue
            }
            await ProjectWidgetCachedFetch.load(
                cache: cache,
                key: Self.cacheKey(row.target),
                accountId: row.target.accountId,
                maxAge: Self.maxAge,
                now: now(),
                update: { update(row.id, to: $0) },
                fetch: { try await service.summary(projectId: row.target.projectId, account: account) }
            )
        }
    }

    static func cacheKey(_ target: HomeWidgetFirebaseTarget) -> String {
        "remoteconfig.\(target.accountId).\(target.projectId)"
    }

    private func update(_ id: String, to state: ProjectWidgetRowState<RemoteConfigSummary>) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].state = state
    }

    func makeView() -> AnyView {
        AnyView(RemoteConfigWidgetView(widget: self))
    }
}

// MARK: - View

private struct RemoteConfigWidgetView: View {

    @ObservedObject var widget: RemoteConfigWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .remoteConfig)
            if widget.rows.isEmpty {
                HomeWidgetEmptyRow(
                    icon: "flame",
                    text: String(localized: "No Firebase project linked", comment: "Remote Config widget: the project links no Firebase project.")
                )
            } else {
                ForEach(widget.rows.prefix(isCompact ? 1 : .max)) { row in
                    buildRow(row)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildRow(_ row: RemoteConfigProjectRow) -> some View {
        ProjectWidgetRowButton {
            guard let account = row.account else { return }
            let project = FirebaseProjectModel(id: row.target.projectId, displayName: row.target.displayName, projectId: row.target.projectId)
            coordinator.navigateToRemoteConfig(project: project, account: account)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.target.displayName)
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
    private func buildDetail(_ state: ProjectWidgetRowState<RemoteConfigSummary>) -> some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .failed(let failure):
            Text(failure.message)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .loaded(let summary, _):
            if let time = summary.updateTime {
                Text(String(localized: "Published \(time.formatted(.relative(presentation: .named).locale(.app)))", comment: "Release timeline and Remote Config widget: when a Remote Config template was published (relative date, e.g. \"2 days ago\")."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(String(localized: "\(summary.parameterCount) parameters", comment: "Remote Config widget: how many parameters the template has (groups included)."))
                .font(isCompact ? .title3.weight(.bold) : .subheadline.weight(.semibold))
                .monospacedDigit()
            if !isCompact {
                let details = [
                    summary.versionNumber.map { String(localized: "Version \($0)", comment: "Remote Config widget: the template's version number.") },
                    String(localized: "\(summary.conditionCount) conditions", comment: "Remote Config widget: how many conditions the template has."),
                    summary.updatedBy
                ].compactMap { $0 }
                Text(details.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
    }
}
