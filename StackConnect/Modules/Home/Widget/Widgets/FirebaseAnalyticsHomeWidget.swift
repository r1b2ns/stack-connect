import SwiftUI

// MARK: - Flavors

/// Which of the three Firebase Analytics widgets: they share the model and the
/// card, and differ only in the number they show.
protocol FirebaseAnalyticsHomeWidgetFlavor {
    static var kind: HomeWidgetKind { get }
}

enum FirebaseRealtimeWidgetFlavor: FirebaseAnalyticsHomeWidgetFlavor {
    static let kind = HomeWidgetKind.firebaseRealtime
}

enum FirebaseActiveUsersWidgetFlavor: FirebaseAnalyticsHomeWidgetFlavor {
    static let kind = HomeWidgetKind.firebaseActiveUsers
}

enum FirebaseStabilityWidgetFlavor: FirebaseAnalyticsHomeWidgetFlavor {
    static let kind = HomeWidgetKind.firebaseStability
}

typealias FirebaseRealtimeHomeWidget = FirebaseAnalyticsHomeWidget<FirebaseRealtimeWidgetFlavor>
typealias FirebaseActiveUsersHomeWidget = FirebaseAnalyticsHomeWidget<FirebaseActiveUsersWidgetFlavor>
typealias FirebaseStabilityHomeWidget = FirebaseAnalyticsHomeWidget<FirebaseStabilityWidgetFlavor>

// MARK: - State

enum FirebaseAnalyticsHomeWidgetState: Equatable {
    case loading
    /// Saved without a project (the onboarding's preset): pinned to the
    /// first Firebase project once one is synced. `hasFirebaseAccount`:
    /// whether a Firebase account is stored yet.
    case notPinned(hasFirebaseAccount: Bool)
    /// Its Firebase account was deleted.
    case unavailable
    /// The account's Google sign-in must grant Analytics (or sign in again):
    /// only the dashboard asks.
    case needsAccess(FirebaseAnalyticsWidgetProject)
    /// Pinned, but no numbers fetched yet.
    case noData(FirebaseAnalyticsWidgetProject)
    case ready(FirebaseAnalyticsWidgetProject, FirebaseAnalyticsWidgetMetrics)

    var project: FirebaseAnalyticsWidgetProject? {
        switch self {
        case .loading, .unavailable, .notPinned: return nil
        case .needsAccess(let project), .noData(let project), .ready(let project, _): return project
        }
    }
}

// MARK: - Widget

/// A Home widget showing one number of one Firebase project (realtime users,
/// active users or crash-free users), read from the widgets' snapshot
/// (`FirebaseAnalyticsWidgetRefresher`). The Home refreshes the snapshot; this
/// widget never calls the network.
@MainActor
final class FirebaseAnalyticsHomeWidget<Flavor: FirebaseAnalyticsHomeWidgetFlavor>: HomeWidget, ObservableObject {

    static var kind: HomeWidgetKind { Flavor.kind }

    let configuration: HomeWidgetConfiguration

    @Published private(set) var state: FirebaseAnalyticsHomeWidgetState = .loading
    @Published private(set) var isLoading = false

    private let storage: PersistentStorable
    private let refresher: FirebaseAnalyticsWidgetRefreshing

    init(
        configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        refresher: FirebaseAnalyticsWidgetRefreshing
    ) {
        self.configuration = configuration
        self.storage = storage
        self.refresher = refresher
    }

    /// The pinned project, with the name the snapshot knows.
    var target: HomeWidgetFirebaseTarget? {
        guard var target = configuration.firebaseProject else { return nil }
        if let name = state.project?.displayName { target.displayName = name }
        return target
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }

        let snapshot = refresher.currentSnapshot()
        guard let target = configuration.firebaseProject else {
            let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
            state = .notPinned(hasFirebaseAccount: accounts.contains { $0.providerType == .firebase })
            return
        }
        guard let account = try? await storage.fetch(AccountModel.self, id: target.accountId),
              account.providerType == .firebase else {
            Log.print.notice("[Widget][Firebase] Account of \(target.projectId, privacy: .public) is gone")
            state = .unavailable
            return
        }
        let project = snapshot?.project(id: target.id)
            ?? FirebaseAnalyticsWidgetProject(accountId: target.accountId, projectId: target.projectId,
                                              displayName: target.displayName, accountName: account.name)
        if refresher.access(for: account) == .needsAccess {
            state = .needsAccess(project)
        } else if let metrics = project.metrics {
            state = .ready(project, metrics)
        } else {
            state = .noData(project)
        }
    }

    func makeView() -> AnyView {
        AnyView(FirebaseAnalyticsHomeWidgetView(widget: self))
    }
}

// MARK: - View

private struct FirebaseAnalyticsHomeWidgetView<Flavor: FirebaseAnalyticsHomeWidgetFlavor>: View {

    @ObservedObject var widget: FirebaseAnalyticsHomeWidget<Flavor>
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var kind: HomeWidgetKind { Flavor.kind }

    var body: some View {
        StackTrackedButton(.widgetAnalytics, onCurrentScreenOr: .home) {
            if let target = widget.target {
                coordinator.openAnalyticsDashboard(target)
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                buildHeader()
                buildContent()
                if case let .ready(_, metrics) = widget.state {
                    FirebaseAnalyticsUpdatedLabel(date: metrics.updatedAt)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(widget.target == nil)
    }

    private func buildHeader() -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: kind.systemImage)
                    .font(.headline)
                    .foregroundStyle(kind.tintColor)
                Text(kind.displayName)
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                FirebaseAnalyticsBadge()
            }
            if let name = widget.target?.displayName {
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch widget.state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 60)
        case .notPinned(let hasFirebaseAccount):
            HomeWidgetEmptyRow(
                icon: hasFirebaseAccount ? "clock" : "link.badge.plus",
                text: hasFirebaseAccount
                    ? String(localized: "Shows your first Firebase project once it syncs", comment: "Firebase Analytics Home widget added by the onboarding: a Firebase account exists, its first project is pinned once synced.")
                    : String(localized: "Connect a Firebase account to fill it", comment: "Firebase Analytics Home widget added by the onboarding: no Firebase account yet.")
            )
        case .unavailable:
            HomeWidgetEmptyRow(
                icon: "questionmark.folder",
                text: String(localized: "This Firebase project is no longer available", comment: "Firebase Analytics Home widget: its account was deleted.")
            )
        case .needsAccess:
            HomeWidgetEmptyRow(
                icon: "lock.fill",
                text: String(localized: "Open dashboard to grant access", comment: "Firebase Analytics Home widget: the Google sign-in must grant Analytics; tapping opens the dashboard, which asks.")
            )
        case .noData:
            HomeWidgetEmptyRow(
                icon: "clock",
                text: String(localized: "No data yet", comment: "Firebase Analytics Home widget: nothing fetched for the project yet.")
            )
        case let .ready(_, metrics):
            switch kind {
            case .firebaseActiveUsers:
                FirebaseActiveUsersContent(metrics: metrics)
            case .firebaseStability:
                FirebaseStabilityContent(metrics: metrics)
            default:
                FirebaseRealtimeContent(metrics: metrics)
            }
        }
    }
}

// MARK: - Content

private struct FirebaseRealtimeContent: View {
    let metrics: FirebaseAnalyticsWidgetMetrics

    var body: some View {
        if let total = metrics.realtimeTotal {
            VStack(alignment: .leading, spacing: 6) {
                Text(total.formatted())
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                Text(String(localized: "Users in last 30 minutes"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                StackMiniBarChart(values: metrics.realtimePerMinute, tint: .blue)
                    .frame(height: 44)
                    .accessibilityLabel(String(localized: "Users per minute"))
            }
            .accessibilityElement(children: .combine)
        } else {
            StackNoDataPlaceholder(height: 60)
        }
    }
}

private struct FirebaseActiveUsersContent: View {
    let metrics: FirebaseAnalyticsWidgetMetrics

    var body: some View {
        if metrics.hasActiveUsers {
            VStack(alignment: .leading, spacing: 10) {
                StackKPIRow(spacing: 8) {
                    StackKPITile(title: String(localized: "Daily", comment: "Active users widget: users active in the last day (DAU)."),
                                 value: (metrics.dau ?? 0).formatted(), tint: .purple)
                    StackKPITile(title: String(localized: "Weekly", comment: "Active users widget: users active in the last 7 days (WAU)."),
                                 value: (metrics.wau ?? 0).formatted(), tint: .purple)
                    StackKPITile(title: String(localized: "Monthly", comment: "Active users widget: users active in the last 28 days (MAU)."),
                                 value: (metrics.mau ?? 0).formatted(), tint: .purple)
                }
                if metrics.dauSeries.count > 1 {
                    StackSparkline(values: metrics.dauSeries, tint: .purple)
                        .frame(height: 40)
                    Text(String(localized: "Daily active users, last 30 days", comment: "Active users widget: caption of the sparkline."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            StackNoDataPlaceholder(height: 60)
        }
    }
}

private struct FirebaseStabilityContent: View {
    let metrics: FirebaseAnalyticsWidgetMetrics

    var body: some View {
        if let rate = metrics.crashFreeRate {
            let level = CrashFreeLevel(rate: rate)
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: level.systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(level.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(FirebaseAnalyticsWidgetMetrics.formattedRate(rate))
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(level.color)
                    Text(String(localized: "Crash-free users · last 30 days", comment: "Stability widget: what the percentage measures."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(level.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(level.color)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            StackNoDataPlaceholder(height: 60)
        }
    }
}

// MARK: - Pieces

/// The Firebase flame and name, top right of a Firebase Analytics widget.
struct FirebaseAnalyticsBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "flame.fill")
            Text(verbatim: "Firebase")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.orange)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.orange.opacity(0.12), in: Capsule())
    }
}

/// "Updated 14:05": when the numbers were fetched (they can be stale).
struct FirebaseAnalyticsUpdatedLabel: View {
    let date: Date

    var body: some View {
        Text(String(localized: "Updated \(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .app)))",
                    comment: "Firebase Analytics widget footer: when the app fetched the numbers."))
            .font(.caption2)
            .foregroundStyle(.tertiary)
    }
}

extension CrashFreeLevel {
    /// One word on how healthy the rate is.
    var title: String {
        switch self {
        case .good:
            return String(localized: "Healthy", comment: "Stability widget: crash-free users at or above 99.5%.")
        case .warning:
            return String(localized: "Needs attention", comment: "Stability widget: crash-free users between 98% and 99.5%.")
        case .critical:
            return String(localized: "Critical", comment: "Stability widget: crash-free users below 98%.")
        }
    }
}
