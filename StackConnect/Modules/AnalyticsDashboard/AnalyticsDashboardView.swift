import SwiftUI
import Charts

// MARK: - Factory

@MainActor
struct AnalyticsDashboardViewFactory {
    static func build(project: FirebaseProjectModel, account: AccountModel) -> some View {
        AnalyticsDashboardEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct AnalyticsDashboardEntry: View {
    let project: FirebaseProjectModel
    let account: AccountModel

    @StateObject private var viewModel: AnalyticsDashboardViewModel

    init(project: FirebaseProjectModel, account: AccountModel) {
        self.project = project
        self.account = account
        _viewModel = StateObject(wrappedValue: AnalyticsDashboardViewModel(project: project, account: account))
    }

    var body: some View {
        AnalyticsDashboardView(viewModel: viewModel)
    }
}

// MARK: - View

struct AnalyticsDashboardView<ViewModel: AnalyticsDashboardViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        buildContent()
            .googleAccessPrompt(viewModel.uiState.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .navigationTitle(String(localized: "Analytics Dashboard"))
            .trackScreen(.analyticsDashboard)
            .navigationBarTitleDisplayMode(.inline)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.uiState.error {
            buildError(error)
        } else {
            buildDashboard()
        }
    }

    private func buildError(_ message: String) -> some View {
        StackErrorContentView(
            message: message,
            reportContext: errorReportContext,
            errorCategory: viewModel.uiState.errorCategory,
            onRetry: { Task { await viewModel.load() } }
        ) {
            StackFirebaseErrorActions(
                activationURL: viewModel.uiState.apiActivationURL,
                accessRequest: viewModel.uiState.accessRequest,
                screen: .analyticsDashboard
            )
        }
    }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(
            screen: String(localized: "Analytics Dashboard"),
            account: viewModel.uiState.account,
            appName: viewModel.uiState.project.displayName,
            appIdentifier: viewModel.uiState.project.projectId,
            technicalDetails: viewModel.uiState.errorDetails
        )
    }

    private func buildDashboard() -> some View {
        ScrollView {
            LazyVStack(spacing: 20) {
                buildRealtimeCard()
                buildKeyMetrics()
                buildSummaryCards()
                buildActivityChart()
                buildCardGrid {
                    buildRankedCard(
                        title: String(localized: "Events by count"),
                        systemImage: "list.number",
                        items: viewModel.uiState.topEvents,
                        tint: .blue
                    )
                    buildRankedCard(
                        title: String(localized: "Key events"),
                        systemImage: "star",
                        items: viewModel.uiState.keyEvents,
                        tint: .orange
                    )
                }
                buildRetentionCard()
                buildCardGrid {
                    buildRankedCard(
                        title: String(localized: "Users by country"),
                        systemImage: "globe",
                        items: viewModel.uiState.countries,
                        tint: .teal
                    )
                    buildRankedCard(
                        title: String(localized: "Users by platform"),
                        systemImage: "iphone",
                        items: viewModel.uiState.platforms,
                        tint: .indigo
                    )
                    buildRankedCard(
                        title: String(localized: "Users by app version"),
                        systemImage: "number",
                        items: viewModel.uiState.appVersions,
                        tint: .purple
                    )
                }
                buildRankedCard(
                    title: String(localized: "New users by source / medium"),
                    systemImage: "arrow.down.forward.circle",
                    items: viewModel.uiState.acquisition,
                    tint: .green
                )
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }

    /// Cards side by side when there is room (iPad, Mac), stacked otherwise.
    private func buildCardGrid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 20) {
            content()
        }
    }

    // MARK: - Realtime

    private func buildRealtimeCard() -> some View {
        StackCard(
            title: String(localized: "Users in last 30 minutes"),
            systemImage: "dot.radiowaves.left.and.right"
        ) {
            if let realtime = viewModel.uiState.realtime {
                VStack(alignment: .leading, spacing: 8) {
                    Text(realtime.totalUsers.formatted())
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                    Text(String(localized: "Users per minute"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    buildRealtimeChart(realtime)
                }
            } else {
                StackNoDataPlaceholder()
            }
        }
    }

    private func buildRealtimeChart(_ realtime: AnalyticsRealtime) -> some View {
        Chart(Array(realtime.usersPerMinute.enumerated()), id: \.offset) { minute in
            BarMark(
                x: .value("Minute", -minute.offset),
                y: .value("Users", minute.element)
            )
            .foregroundStyle(Color.blue.gradient)
        }
        .chartXScale(domain: -30...1)
        .chartXAxis {
            AxisMarks(values: [-29, -15, 0]) { value in
                let minute = value.as(Int.self) ?? 0
                // Edge labels anchored inwards so they aren't clipped.
                AxisValueLabel(anchor: minute == 0 ? .topTrailing : (minute == -29 ? .topLeading : .top)) {
                    Text(minute == 0 ? String(localized: "Now") : String(localized: "\(-minute) min ago"))
                }
                .font(.caption2)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color(.separator))
                AxisValueLabel()
                    .font(.caption2)
            }
        }
        .frame(height: 120)
        .accessibilityLabel(String(localized: "Users per minute"))
    }

    // MARK: - Key Metrics

    private func buildKeyMetrics() -> some View {
        let metrics = viewModel.uiState.keyMetrics
        let noData = String(localized: "No data available")
        let newUsers = StackKPITile(
            title: String(localized: "New users"),
            value: metrics.map { $0.newUsers.formatted() } ?? "–",
            footnote: metrics == nil ? noData : nil,
            tint: .blue
        )
        let engagement = StackKPITile(
            title: String(localized: "Avg. engagement time"),
            value: metrics?.averageEngagementTime.map(Self.formatDuration) ?? "–",
            footnote: metrics?.averageEngagementTime == nil ? noData : String(localized: "per active user"),
            tint: .purple
        )
        let revenue = StackKPITile(
            title: String(localized: "Total revenue"),
            value: metrics.map { $0.totalRevenue.formatted(.currency(code: $0.currencyCode)) } ?? "–",
            footnote: metrics == nil ? noData : nil,
            tint: .green
        )
        let crashFree = StackKPITile(
            title: String(localized: "Crash-free users"),
            value: viewModel.uiState.crashFreeUsersRate.map(Self.formatPercent) ?? "–",
            footnote: viewModel.uiState.crashFreeUsersRate == nil ? noData : nil,
            tint: .orange
        )
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Overview"))
                    .font(.headline)
                Text(String(localized: "Last 30 days"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // One row of four when it fits (iPad, Mac), else 2 × 2.
            ViewThatFits(in: .horizontal) {
                StackKPIRow { newUsers; engagement; revenue; crashFree }
                VStack(spacing: 12) {
                    StackKPIRow { newUsers; engagement }
                    StackKPIRow { revenue; crashFree }
                }
            }
        }
    }

    // MARK: - Summary Cards

    private func buildSummaryCards() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Active Users"))
                .font(.headline)
                .padding(.bottom, 2)

            StackKPIRow {
                StackKPITile(
                    title: String(localized: "Today"),
                    value: viewModel.uiState.currentDAU.formatted(),
                    footnote: String(localized: "DAU"),
                    tint: .blue
                )
                StackKPITile(
                    title: String(localized: "7 Days"),
                    value: viewModel.uiState.currentWAU.formatted(),
                    footnote: String(localized: "WAU"),
                    tint: .orange
                )
                StackKPITile(
                    title: String(localized: "28 Days"),
                    value: viewModel.uiState.currentMAU.formatted(),
                    footnote: String(localized: "MAU"),
                    tint: .green
                )
            }
        }
    }

    // MARK: - Activity Chart

    private func buildActivityChart() -> some View {
        StackCard(
            title: String(localized: "User activity over time"),
            subtitle: String(localized: "Active users in the past 30 days")
        ) {
            if viewModel.uiState.chartPoints.isEmpty {
                StackNoDataPlaceholder(height: 200)
            } else {
                buildChart()
                buildChartLegend()
            }
        }
    }

    private func buildChart() -> some View {
        Chart(viewModel.uiState.chartPoints) { point in
            LineMark(
                x: .value("Date", point.date, unit: .day),
                y: .value("Users", point.value)
            )
            .foregroundStyle(by: .value("Series", point.series.rawValue))
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2))

            AreaMark(
                x: .value("Date", point.date, unit: .day),
                y: .value("Users", point.value)
            )
            .foregroundStyle(by: .value("Series", point.series.rawValue))
            .opacity(0.08)
            .interpolationMethod(.catmullRom)
        }
        .chartForegroundStyleScale([
            ActiveUsersSeries.dau.rawValue: Color.blue,
            ActiveUsersSeries.wau.rawValue: Color.orange,
            ActiveUsersSeries.mau.rawValue: Color.green
        ])
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 7)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color(.separator))
                AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(.app))
                    .font(.caption2)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color(.separator))
                AxisValueLabel()
                    .font(.caption2)
            }
        }
        .chartLegend(.hidden)
        .frame(height: 220)
    }

    private func buildChartLegend() -> some View {
        HStack(spacing: 16) {
            ForEach(ActiveUsersSeries.allCases) { series in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(series.color)
                        .frame(width: 20, height: 3)
                    Text(series.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Ranked Lists

    private func buildRankedCard(title: String, systemImage: String, items: [AnalyticsRankedItem], tint: Color) -> some View {
        StackCard(title: title, systemImage: systemImage, subtitle: String(localized: "Last 30 days")) {
            if items.isEmpty {
                StackNoDataPlaceholder()
            } else {
                StackRankedBarList(
                    items: items.map { .init(name: $0.name, value: Double($0.value), formattedValue: $0.value.formatted()) },
                    tint: tint
                )
            }
        }
    }

    // MARK: - Retention

    private func buildRetentionCard() -> some View {
        StackCard(
            title: String(localized: "User retention"),
            systemImage: "arrow.counterclockwise",
            subtitle: String(localized: "Share of each week's new users who came back")
        ) {
            let cohorts = viewModel.uiState.retention
            if cohorts.isEmpty {
                StackNoDataPlaceholder()
            } else {
                let weeks = cohorts.map(\.retention.count).max() ?? 0
                StackCohortGrid(
                    columnTitles: (0..<weeks).map { String(localized: "Week \($0)") },
                    rows: cohorts.map { cohort in
                        .init(
                            id: cohort.id.description,
                            label: Self.formatWeek(cohort.weekStart),
                            size: cohort.users.formatted(),
                            values: cohort.retention
                        )
                    },
                    tint: .indigo
                )
            }
        }
    }

    // MARK: - Formatting

    /// "Oct 26": cohort weeks are UTC days.
    private static func formatWeek(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(.app)
        style.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return date.formatted(style)
    }

    /// "2m 14s" (localized units).
    private static func formatDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(seconds.rounded()))
            .formatted(.units(allowed: [.minutes, .seconds], width: .narrow).locale(.app))
    }

    /// 0.9934 → "99.34%".
    private static func formatPercent(_ ratio: Double) -> String {
        ratio.formatted(.percent.precision(.fractionLength(0...2)))
    }
}

// MARK: - Series color helper

extension ActiveUsersSeries {
    var color: Color {
        switch self {
        case .dau: return .blue
        case .wau: return .orange
        case .mau: return .green
        }
    }
}
