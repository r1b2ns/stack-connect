import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectHomeViewFactory {
    /// A project's home, pushed on the stack of the `HomeCoordinator` in the
    /// environment (`HomeRoute.project(id:)`).
    static func build(projectId: UUID) -> some View {
        ProjectHomeEntry(projectId: projectId)
    }
}

// MARK: - Entry

private struct ProjectHomeEntry: View {
    @StateObject private var viewModel: ProjectHomeViewModel
    @StateObject private var releasesViewModel = ProjectReleasesViewModel.live()
    @StateObject private var coordinator = ProjectHomeCoordinator()

    init(projectId: UUID) {
        _viewModel = StateObject(wrappedValue: ProjectHomeViewModel(projectId: projectId))
    }

    var body: some View {
        ProjectHomeView(viewModel: viewModel, releasesViewModel: releasesViewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// A project's home (plan `projects.md` §8): its icon and name, then a
/// Dashboard / Releases switch. The dashboard is the project's widgets,
/// scoped to its links: a 2-column grid on regular width (iPad), one widget
/// per row on compact width (iPhone); Releases is the release timeline
/// (`ProjectReleasesView`), loaded when first shown.
struct ProjectHomeView<ViewModel: ProjectHomeViewModelProtocol, Releases: ProjectReleasesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @ObservedObject var releasesViewModel: Releases
    @EnvironmentObject private var coordinator: ProjectHomeCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// On top of the stack: leaving after a deletion waits until the
    /// services screen (which deleted it) is gone.
    @State private var isVisible = false

    private var state: ProjectHomeUiState { viewModel.uiState }

    /// Two columns on regular width only: half of a compact width is too
    /// narrow for a widget, so every widget takes the full width there.
    private var columns: Int {
        ProjectDashboardLayout.columns(isRegularWidth: horizontalSizeClass == .regular)
    }

    var body: some View {
        buildContent()
            .navigationTitle(state.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .sheet(item: $coordinator.sheet) { sheet in
                switch sheet {
                case .customize:
                    // The dashboard's width decides, not the sheet's: a sheet
                    // on iPad can be compact while the grid has two columns.
                    CustomizeWidgetsView(viewModel: viewModel, offersSizes: columns > 1)
                }
            }
            .alert(
                state.title,
                isPresented: buildErrorBinding(),
                presenting: state.errorMessage
            ) { _ in
                Button(String(localized: "OK")) {}
            } message: { message in
                Text(message)
            }
            .task { await viewModel.load() }
            .onAppear {
                isVisible = true
                if state.isDeleted { dismiss() }
            }
            .onDisappear { isVisible = false }
            .onChange(of: state.isDeleted) { _, isDeleted in
                if isDeleted && isVisible { dismiss() }
            }
            .trackScreen(.projectHome)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.isMissing {
            ContentUnavailableView(
                String(localized: "Project Not Found", comment: "Project services: the project was deleted."),
                systemImage: "square.grid.2x2",
                description: Text(String(localized: "This project was deleted.", comment: "Project services: the project was deleted."))
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    buildHeader()
                    buildSegmentPicker()
                    switch state.segment {
                    case .dashboard:
                        buildDashboard()
                    case .releases:
                        buildReleases()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable {
                await viewModel.refresh()
                if state.segment == .releases { await releasesViewModel.refresh() }
            }
        }
    }

    private func buildHeader() -> some View {
        HStack(spacing: 12) {
            ProjectIconView(name: state.title, color: state.project?.colorKey ?? .blue, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title)
                    .font(.title2)
                    .fontWeight(.bold)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if let project = state.project {
                    Text(ProjectCopy.itemsLinked(project.visibleLinks.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !project.linkedServices.isEmpty {
                        ProjectServiceBadges(services: project.linkedServices)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("projectHome.header")
    }

    private func buildSegmentPicker() -> some View {
        Picker(
            String(localized: "Section", comment: "Project home: accessibility label of the Dashboard / Releases switch."),
            selection: $viewModel.uiState.segment
        ) {
            ForEach(ProjectHomeSegment.allCases) { segment in
                Text(segment.title).tag(segment)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("projectHome.segment")
    }

    // MARK: - Dashboard

    @ViewBuilder
    private func buildDashboard() -> some View {
        if state.showsEmptyDashboard {
            HomeWidgetsEmptyState(
                message: String(localized: "Add widgets to follow this project's apps and services right from here.",
                                comment: "Project home: empty dashboard message."),
                actionTitle: String(localized: "Add Widget", comment: "Project home: empty dashboard button that opens Customize Widgets."),
                screen: .projectHome
            ) {
                coordinator.presentCustomize()
            }
            .accessibilityIdentifier("projectHome.emptyDashboard")
        } else {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(state.dashboardRows(columns: columns)) { row in
                    buildDashboardRow(row)
                }
            }
            // A container of its own: an identifier on a plain stack is
            // pushed down onto every child, hiding each widget's identifier.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("projectHome.dashboard")
        }
    }

    /// Two columns: compact widgets one column each, an expanded one both
    /// columns. One column: every widget alone, full width.
    @ViewBuilder
    private func buildDashboardRow(_ row: ProjectDashboardRow) -> some View {
        GridRow(alignment: .top) {
            ForEach(row.widgets, id: \.id) { widget in
                buildWidget(widget)
                    .gridCellColumns(columns > 1 && widget.configuration.size == .expanded ? 2 : 1)
            }
            if columns > 1, row.widgets.count == 1, row.widgets.first?.configuration.size == .compact {
                Color.clear
                    .gridCellUnsizedAxes(.vertical)
            }
        }
    }

    private func buildWidget(_ widget: any HomeWidget) -> some View {
        HomeWidgetContainerView(widget: widget)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("projectHome.widget.\(widget.kind.rawValue)")
    }

    // MARK: - Releases

    @ViewBuilder
    private func buildReleases() -> some View {
        if let scope = state.scope {
            ProjectReleasesView(viewModel: releasesViewModel, scope: scope) {
                homeCoordinator.navigateToProjects(.services(id: state.projectId))
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if state.project != nil {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    homeCoordinator.navigateToProjects(.services(id: state.projectId))
                } label: {
                    Label(String(localized: "Linked Services", comment: "Project home: opens the project's linked services."), systemImage: "link")
                }
                .accessibilityIdentifier("projectHome.services")

                Button(String(localized: "Edit")) {
                    coordinator.presentCustomize()
                }
                .accessibilityIdentifier("projectHome.edit")
            }
        }
    }

    // MARK: - Bindings

    private func buildErrorBinding() -> Binding<Bool> {
        Binding(
            get: { viewModel.uiState.errorMessage != nil },
            set: { if !$0 { viewModel.uiState.errorMessage = nil } }
        )
    }
}
