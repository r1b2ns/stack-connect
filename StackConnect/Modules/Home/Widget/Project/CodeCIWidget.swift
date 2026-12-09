import SwiftUI

/// One linked repository of the CI widget.
struct CodeCIRepositoryRow: Identifiable, Hashable {
    let entry: ProjectRepositoryEntry
    var state: ProjectWidgetRowState<CodeCISummary>

    var id: String { "\(entry.accountId).\(entry.host.rawValue).\(entry.path)" }

    /// The repository's name, or its path's last component while unknown.
    var name: String { entry.repository?.name ?? entry.fallbackName }
}

/// What the compact CI widget shows for several repositories.
struct CodeCIOverview: Hashable {
    /// The most urgent latest run among the repositories (failed first),
    /// `nil` while none is known.
    let status: CodePipelineStatus?
    /// Open pull / merge requests summed over the repositories that answered.
    let openPullRequestCount: Int
    let repositoryCount: Int
    /// A repository answered "100+": the sum is a lower bound.
    var openPullRequestCountIsLowerBound = false

    /// Most urgent first: what the compact widget shows for several
    /// repositories.
    static let urgency: [CodePipelineStatus] = [.failed, .running, .queued, .cancelled, .neutral, .skipped, .succeeded]

    static func build(_ rows: [CodeCIRepositoryRow]) -> CodeCIOverview {
        let summaries = rows.compactMap(\.state.value)
        let statuses = Set(summaries.compactMap { $0.latestRun?.status })
        return CodeCIOverview(
            status: urgency.first(where: statuses.contains),
            openPullRequestCount: summaries.reduce(0) { $0 + ($1.openPullRequestCount ?? 0) },
            repositoryCount: rows.count,
            openPullRequestCountIsLowerBound: summaries.contains { $0.openPullRequestCount != nil && $0.openPullRequestCountIsLowerBound == true }
        )
    }

    /// "3 open pull requests" / "3 open merge requests" (GitLab); none reads
    /// "No open pull requests". Without a host (several repositories), "pull
    /// requests". A lower bound (one page read) reads "100+ open pull requests".
    static func openRequestsText(_ count: Int, host: CodeHostKind?, isLowerBound: Bool = false) -> String {
        if count == 0 && !isLowerBound {
            if host == .gitlab {
                return String(localized: "No open merge requests", comment: "CI widget: a GitLab repository has no open merge request.")
            }
            return String(localized: "No open pull requests", comment: "CI widget: no open pull request in a repository (GitHub, Azure DevOps) or in all the project's repositories.")
        }
        if isLowerBound {
            if host == .gitlab {
                return String(localized: "\(count)+ open merge requests", comment: "CI widget: open GitLab merge requests of a repository, at least this many (only the first page was read, e.g. 100+).")
            }
            return String(localized: "\(count)+ open pull requests", comment: "CI widget: open pull requests, at least this many (only the first page was read, e.g. 100+).")
        }
        if host == .gitlab {
            return String(localized: "\(count) open merge requests", comment: "CI widget: open GitLab merge requests of a repository.")
        }
        return String(localized: "\(count) open pull requests", comment: "CI widget: open pull requests of a repository (GitHub, Azure DevOps) or of all the project's repositories.")
    }
}

/// CI & Pull Requests (project dashboards, plan `projects.md` §5, phase 5b):
/// for each linked repository, the latest pipeline run on its default branch
/// and its open pull / merge requests (`CodeCISummaryFetching`, the
/// repository detail screen's calls). Cached answer first, the network when
/// it is older than `maxAge`. A repository whose account or stored list no
/// longer has it shows as unavailable, without a call.
@MainActor
final class CodeCIWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .codeCI
    static let maxAge: TimeInterval = 15 * 60
    /// Rows of the expanded widget; the rest is "+N more".
    static let expandedLimit = 5

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var rows: [CodeCIRepositoryRow] = []
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable
    private let service: any CodeCISummaryFetching
    private let now: () -> Date

    init(
        configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        scope: WidgetScope,
        service: any CodeCISummaryFetching,
        now: @escaping () -> Date = Date.init
    ) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
        self.service = service
        self.now = now
    }

    var overview: CodeCIOverview { CodeCIOverview.build(rows) }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let items = scope.projectScope?.items ?? []
        let entries = await ProjectRepositoryCatalog.entries(for: items, storage: storage)
        rows = entries.map { CodeCIRepositoryRow(entry: $0, state: .loading) }
        let cache = ProjectWidgetCache<CodeCISummary>(storage: storage)
        for row in rows {
            guard let account = row.entry.account, let repository = row.entry.repository,
                  account.allowsRepository(repository) else {
                update(row.id, to: .failed(.unavailable))
                continue
            }
            await ProjectWidgetCachedFetch.load(
                cache: cache,
                key: Self.cacheKey(row.entry),
                accountId: row.entry.accountId,
                maxAge: Self.maxAge,
                now: now(),
                update: { update(row.id, to: $0) },
                fetch: { try await service.summary(of: repository, account: account) }
            )
        }
    }

    static func cacheKey(_ entry: ProjectRepositoryEntry) -> String {
        "codeci.\(entry.accountId).\(entry.host.rawValue).\(entry.path)"
    }

    private func update(_ id: String, to state: ProjectWidgetRowState<CodeCISummary>) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].state = state
    }

    func makeView() -> AnyView {
        AnyView(CodeCIWidgetView(widget: self))
    }
}

// MARK: - View

private struct CodeCIWidgetView: View {

    @ObservedObject var widget: CodeCIWidget
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var isCompact: Bool { widget.configuration.size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .codeCI, count: isCompact ? 0 : widget.rows.count)
            buildContent()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if widget.rows.isEmpty {
            if widget.isLoading {
                ProjectWidgetLoadingRow()
            } else {
                HomeWidgetEmptyRow(
                    icon: "chevron.left.forwardslash.chevron.right",
                    text: String(localized: "No repository linked", comment: "CI widget: the project links no repository.")
                )
            }
        } else if isCompact, widget.rows.count > 1 {
            buildOverview()
        } else {
            let visible = widget.rows.prefix(isCompact ? 1 : CodeCIWidget.expandedLimit)
            ForEach(visible) { row in
                buildRow(row)
            }
            if widget.rows.count > visible.count {
                Text(String(localized: "+\(widget.rows.count - visible.count) more", comment: "Project widgets: how many more rows a compact widget hides."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Compact, several repositories

    private func buildOverview() -> some View {
        let overview = widget.overview
        return ProjectWidgetRowButton {
            open(widget.rows.first)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let status = overview.status {
                        StackPipelineStatusPill(status: status)
                    } else if widget.rows.contains(where: { $0.state == .loading }) {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(String(localized: "\(overview.repositoryCount) repositories", comment: "CI widget (compact): how many repositories the project links."))
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(CodeCIOverview.openRequestsText(overview.openPullRequestCount, host: nil, isLowerBound: overview.openPullRequestCountIsLowerBound))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("codeCI.overview")
    }

    // MARK: Row

    private func buildRow(_ row: CodeCIRepositoryRow) -> some View {
        ProjectWidgetRowButton {
            open(row)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                StackIconTile(systemName: row.entry.host.providerType.iconName, color: row.entry.host.providerType.color,
                              size: isCompact ? 24 : 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    buildDetail(row)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("codeCI.repository.\(row.entry.path)")
    }

    @ViewBuilder
    private func buildDetail(_ row: CodeCIRepositoryRow) -> some View {
        switch row.state {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .failed(let failure):
            Text(failure.message)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .loaded(let summary, _):
            HStack(spacing: 6) {
                if let run = summary.latestRun {
                    StackPipelineStatusPill(status: run.status)
                    if let date = run.finishedAt ?? run.startedAt {
                        Text(date.formatted(.relative(presentation: .named).locale(.app)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text(String(localized: "No CI runs", comment: "CI widget: the repository's default branch has no pipeline run."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let count = summary.openPullRequestCount {
                Text(CodeCIOverview.openRequestsText(count, host: row.entry.host, isLowerBound: summary.openPullRequestCountIsLowerBound ?? false))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Navigation

    /// The repository detail screen, while the repository is known.
    private func open(_ row: CodeCIRepositoryRow?) {
        guard let row, let repository = row.entry.repository, var account = row.entry.account else { return }
        account.fillMissingRules()
        coordinator.navigateToCodeRepositoryDetail(repository: repository, account: account)
    }
}
