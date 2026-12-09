import SwiftUI

/// Running Pipelines (global Home and project dashboards): the CI runs
/// queued or running right now in the watched repositories of every code
/// host account (GitHub, GitLab, Azure DevOps), or only in the project's
/// linked repositories. Offline first: reads what the code host sync stored
/// (`CodeHostRepositorySnapshot`, with the live runs' stages), only for the
/// accounts the sync covers (`SyncService.isSynced`: the host's flag, with
/// or without flag `today`). While the widget is on screen and something
/// runs, the live refresher (`TodayLiveRefresher`, shared with Today) polls
/// those runs by id and the widget reads storage again after each change
/// (deliveries are recorded only while `today` is ON: `DeliveryRecorder`).
/// A row opens the run detail.
@MainActor
final class RunningPipelinesWidget: HomeWidget, ObservableObject {

    static let kind: HomeWidgetKind = .runningPipelines

    let configuration: HomeWidgetConfiguration
    let scope: WidgetScope

    @Published private(set) var content: RunningPipelinesContent = .idle(lastCheckedAt: nil)
    @Published private(set) var isLoading = false
    /// The first `load()` finished (keeps the empty states from flashing).
    @Published private(set) var hasLoaded = false

    private let storage: PersistentStorable
    private let featureFlags: FeatureFlags
    private let liveRefresher: TodayLiveRefreshing
    /// On screen with the app active: polling allowed.
    private(set) var isVisible = false

    init(
        configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        scope: WidgetScope = .everything,
        featureFlags: FeatureFlags = .shared,
        liveRefresher: TodayLiveRefreshing? = nil
    ) {
        self.configuration = configuration
        self.storage = storage
        self.scope = scope
        self.featureFlags = featureFlags
        self.liveRefresher = liveRefresher
            ?? TodayLiveRefresher(storage: storage, featureFlags: featureFlags, recorder: DeliveryRecorder(storage: storage))
    }

    func load() async {
        isLoading = true
        defer {
            isLoading = false
            hasLoaded = true
        }
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        let synced = Set(accounts.filter {
            $0.providerType.codeHost != nil && SyncService.isSynced($0, featureFlags: featureFlags)
        }.map(\.id))
        let snapshots = synced.isEmpty ? [] : ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? [])
        content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: synced, scope: scope)
        startLiveRefreshIfNeeded()
    }

    /// The widget came on screen (with the app active) or left it: polls
    /// the live runs only while it is visible.
    func setVisible(_ visible: Bool) {
        isVisible = visible
        if visible {
            startLiveRefreshIfNeeded()
        } else {
            liveRefresher.stop()
        }
    }

    private func startLiveRefreshIfNeeded() {
        guard isVisible, !liveRefresher.isRunning, !content.runs.isEmpty else { return }
        liveRefresher.start { [weak self] in
            await self?.load()
        }
    }

    func makeView() -> AnyView {
        AnyView(RunningPipelinesWidgetView(widget: self))
    }
}

// MARK: - View

private struct RunningPipelinesWidgetView: View {

    @ObservedObject var widget: RunningPipelinesWidget
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOnScreen = false

    private var size: HomeWidgetSize { widget.configuration.size }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectWidgetHeader(kind: .runningPipelines, count: widget.content.runs.count)
            buildContent()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            isOnScreen = true
            widget.setVisible(scenePhase == .active)
        }
        .onDisappear {
            isOnScreen = false
            widget.setVisible(false)
        }
        .onChange(of: scenePhase) { _, phase in
            widget.setVisible(isOnScreen && phase == .active)
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch widget.content {
        case .noAccounts:
            if widget.hasLoaded {
                HomeWidgetEmptyRow(
                    icon: "chevron.left.forwardslash.chevron.right",
                    text: String(localized: "Connect a GitHub, GitLab or Azure DevOps account to see its running pipelines.",
                                 comment: "Running Pipelines widget: no code host account is connected.")
                )
                .accessibilityIdentifier("runningPipelines.noAccounts")
            } else {
                ProjectWidgetLoadingRow()
            }
        case .idle(let lastCheckedAt):
            if widget.hasLoaded {
                buildIdle(lastCheckedAt: lastCheckedAt)
            } else {
                ProjectWidgetLoadingRow()
            }
        case .running:
            buildRuns()
        }
    }

    // MARK: Idle

    private func buildIdle(lastCheckedAt: Date?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HomeWidgetEmptyRow(
                icon: "checkmark.circle",
                text: String(localized: "Nothing running right now",
                             comment: "Running Pipelines widget: no CI run is running or queued.")
            )
            if let lastCheckedAt {
                HomeWidgetFootnote(text: Self.lastCheckedText(lastCheckedAt))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("runningPipelines.idle")
    }

    /// "Last checked at 10:42" today, with the date before.
    static func lastCheckedText(_ date: Date) -> String {
        let time = Calendar.current.isDateInToday(date)
            ? date.formatted(.dateTime.hour().minute().locale(.app))
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(.app))
        return String(localized: "Last checked at \(time)",
                      comment: "Running Pipelines widget: when the repositories were last synced. The argument is a time like 10:42, or a date and time when not today.")
    }

    // MARK: Runs

    @ViewBuilder
    private func buildRuns() -> some View {
        let visible = widget.content.visibleRuns(size: size)
        ForEach(visible, id: \.self) { pipeline in
            buildRow(pipeline)
        }
        let hidden = widget.content.hiddenCount(size: size)
        if hidden > 0 {
            Text(String(localized: "+\(hidden) more", comment: "Project widgets: how many more rows a compact widget hides."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("runningPipelines.more")
        }
    }

    private func buildRow(_ pipeline: TodayPipelineRun) -> some View {
        StackTrackedButton(.widgetPipelineRun, onCurrentScreenOr: .home) {
            coordinator.open(.pipelineRun(run: pipeline.run, repository: pipeline.repository, accountId: pipeline.accountId))
        } label: {
            StackLiveRunView(pipeline: pipeline, style: .row, identifierPrefix: "runningPipelines.run")
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .accessibilityIdentifier("runningPipelines.run.\(pipeline.repository.name).\(pipeline.run.id)")
    }
}
