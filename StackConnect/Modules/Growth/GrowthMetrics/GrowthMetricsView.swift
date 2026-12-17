import SwiftUI
import Charts

// MARK: - Factory

@MainActor
struct GrowthMetricsViewFactory {
    static func build(project: GrowthProject, account: AccountModel) -> some View {
        GrowthMetricsEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct GrowthMetricsEntry: View {
    @StateObject private var viewModel: GrowthMetricsViewModel

    init(project: GrowthProject, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: GrowthMetricsViewModel(project: project, account: account))
    }

    var body: some View {
        GrowthMetricsView(viewModel: viewModel)
    }
}

// MARK: - View

struct GrowthMetricsView<ViewModel: GrowthMetricsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        buildContent()
            .googleAccessPrompt(viewModel.uiState.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .navigationTitle(GrowthMenuSection.metrics.title)
            .trackScreen(.growthMetrics)
            .navigationBarTitleDisplayMode(.inline)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .toast(isPresented: $viewModel.uiState.showSyncToast, message: String(localized: "Syncing..."))
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && !viewModel.uiState.hasPoints {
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
                screen: .growthMetrics
            )
        }
    }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(
            screen: GrowthMenuSection.metrics.title,
            account: viewModel.uiState.account,
            appName: viewModel.uiState.project.name,
            appIdentifier: viewModel.uiState.project.origin.externalId,
            technicalDetails: viewModel.uiState.errorDetails
        )
    }

    private func buildDashboard() -> some View {
        ScrollView {
            LazyVStack(spacing: 20) {
                buildSummaryCards()
                buildActivityChart()
            }
            .padding(16)
        }
    }

    // MARK: - Summary

    private func buildSummaryCards() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Active Users"))
                .font(.headline)
                .padding(.bottom, 2)

            HStack(spacing: 12) {
                ForEach(GrowthActiveUsersWindow.allCases) { window in
                    buildSummaryCard(window, value: viewModel.uiState.latestActiveUsers(window.interval))
                }
            }
        }
    }

    private func buildSummaryCard(_ window: GrowthActiveUsersWindow, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(window.title)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(value.formatted())
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(window.color)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            Text(window.abbreviation)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fontWeight(.medium)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(window.color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(window.color.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Chart

    private func buildActivityChart() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "User activity over time"))
                    .font(.headline)
                Text(String(localized: "Active users in the past 30 days"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !viewModel.uiState.hasPoints {
                Text(String(localized: "No data available"))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: 200)
            } else {
                buildChart()
                buildLegend()
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var chartPoints: [(window: GrowthActiveUsersWindow, point: MetricPoint)] {
        GrowthActiveUsersWindow.allCases.flatMap { window in
            (viewModel.uiState.activeUsers(window.interval)?.points ?? []).map { (window, $0) }
        }
    }

    private func buildChart() -> some View {
        Chart(Array(chartPoints.enumerated()), id: \.offset) { _, item in
            LineMark(
                x: .value("Date", item.point.date, unit: .day),
                y: .value("Users", item.point.value)
            )
            .foregroundStyle(by: .value("Series", item.window.legend))
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2))

            AreaMark(
                x: .value("Date", item.point.date, unit: .day),
                y: .value("Users", item.point.value)
            )
            .foregroundStyle(by: .value("Series", item.window.legend))
            .opacity(0.08)
            .interpolationMethod(.catmullRom)
        }
        .chartForegroundStyleScale(domain: GrowthActiveUsersWindow.allCases.map(\.legend), range: GrowthActiveUsersWindow.allCases.map(\.color))
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color(.separator))
                AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(.app))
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
        .chartLegend(.hidden)
        .frame(height: 220)
    }

    private func buildLegend() -> some View {
        HStack(spacing: 16) {
            ForEach(GrowthActiveUsersWindow.allCases) { window in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(window.color)
                        .frame(width: 20, height: 3)
                    Text(window.legend)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Windows

/// The three active-users windows the dashboard shows (daily, 7-day, 28-day).
enum GrowthActiveUsersWindow: CaseIterable, Identifiable {
    case daily, weekly, monthly

    var id: Self { self }

    var interval: MetricInterval {
        switch self {
        case .daily: return .day
        case .weekly: return .week
        case .monthly: return .month
        }
    }

    var title: String {
        switch self {
        case .daily: return String(localized: "Today")
        case .weekly: return String(localized: "7 Days")
        case .monthly: return String(localized: "28 Days")
        }
    }

    var abbreviation: String {
        switch self {
        case .daily: return String(localized: "DAU")
        case .weekly: return String(localized: "WAU")
        case .monthly: return String(localized: "MAU")
        }
    }

    /// The legend labels of the Firebase dashboard (untranslated there too).
    var legend: String {
        switch self {
        case .daily: return ActiveUsersSeries.dau.rawValue
        case .weekly: return ActiveUsersSeries.wau.rawValue
        case .monthly: return ActiveUsersSeries.mau.rawValue
        }
    }

    var color: Color {
        switch self {
        case .daily: return .blue
        case .weekly: return .orange
        case .monthly: return .green
        }
    }
}
