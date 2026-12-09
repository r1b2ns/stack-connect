import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectServicesViewFactory {
    /// A project's linked services, pushed on the stack of the
    /// `HomeCoordinator` in the environment (`HomeRoute.project(id:)`).
    static func build(projectId: UUID) -> some View {
        ProjectServicesEntry(projectId: projectId)
    }
}

// MARK: - Entry

private struct ProjectServicesEntry: View {
    @StateObject private var viewModel: ProjectServicesViewModel
    @StateObject private var coordinator = ProjectServicesCoordinator()

    init(projectId: UUID) {
        _viewModel = StateObject(wrappedValue: ProjectServicesViewModel(projectId: projectId))
    }

    var body: some View {
        ProjectServicesView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// The links of a project grouped by service (remove, link more), its name
/// and color, and "Delete Project". Opened from the project home's link
/// button (`HomeRoute.projectServices(id:)`).
struct ProjectServicesView<ViewModel: ProjectServicesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: ProjectServicesCoordinator
    @Environment(\.dismiss) private var dismiss

    private var state: ProjectServicesUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(state.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .sheet(item: $coordinator.sheet) { sheet in
                switch sheet {
                case .addLinks:
                    ProjectWizardViewFactory.build(mode: .addLinks(projectId: state.projectId)) { _ in
                        coordinator.dismissSheet()
                    }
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
            .toast(message: $viewModel.uiState.toastMessage, duration: 2)
            .task { await viewModel.load() }
            // A name typed without pressing Done is kept too.
            .onDisappear { Task { await viewModel.commitName() } }
            .onChange(of: state.isDeleted) { _, isDeleted in
                if isDeleted { dismiss() }
            }
            .trackScreen(.projectServices)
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
            buildForm()
        }
    }

    private func buildForm() -> some View {
        Form {
            buildHeaderSection()
            ForEach(state.sections) { section in
                buildServiceSection(section)
            }
            buildAddLinkSection()
            ProjectIdentitySection(
                name: $viewModel.uiState.name,
                color: buildColorBinding(),
                onSubmitName: { Task { await viewModel.commitName() } }
            )
            buildDeleteSection()
        }
        .accessibilityIdentifier("projectServices.form")
    }

    private func buildHeaderSection() -> some View {
        Section {
            HStack(spacing: 12) {
                ProjectIconView(name: state.project?.name ?? state.name, color: state.color, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.project?.name ?? state.name)
                        .font(.title3)
                        .fontWeight(.semibold)
                    Text(ProjectCopy.itemsLinked(state.linkCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let project = state.project, !project.linkedServices.isEmpty {
                        ProjectServiceBadges(services: project.linkedServices)
                    }
                }
                Spacer(minLength: 0)
                if state.isRefreshing {
                    ProgressView()
                }
            }
            .listRowBackground(Color.clear)
        }
    }

    private func buildServiceSection(_ section: ProjectServicesSection) -> some View {
        Section {
            ForEach(section.links) { info in
                buildLinkRow(info)
            }
        } header: {
            Label(section.service.displayName, systemImage: section.service.systemImage)
        }
    }

    private func buildLinkRow(_ info: ProjectLinkInfo) -> some View {
        HStack {
            ProjectLinkRow(info: info)
            if !info.isAvailable {
                Button(String(localized: "Remove", comment: "Project services: removes an unavailable link from the project.")) {
                    Task { await viewModel.removeLink(info) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("projectServices.removeUnavailable")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { await viewModel.removeLink(info) }
            } label: {
                Label(String(localized: "Remove", comment: "Project services: removes an unavailable link from the project."), systemImage: "minus.circle")
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                Task { await viewModel.removeLink(info) }
            } label: {
                Label(String(localized: "Remove from Project", comment: "Project services: context menu item that removes a link."), systemImage: "minus.circle")
            }
        }
        // The row is the element (its Remove button stays its own).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectServices.link")
    }

    private func buildAddLinkSection() -> some View {
        Section {
            Button {
                coordinator.presentAddLinks()
            } label: {
                Label(String(localized: "Link app, project or repository", comment: "Project services: opens the linking step to add items."), systemImage: "plus.circle.fill")
            }
            .accessibilityIdentifier("projectServices.addLink")
        } footer: {
            if state.sections.isEmpty {
                Text(String(localized: "This project doesn't link anything yet.", comment: "Project services: footer when the project has no links."))
            }
        }
    }

    private func buildDeleteSection() -> some View {
        Section {
            Button(role: .destructive) {
                coordinator.confirmDelete()
            } label: {
                Text(String(localized: "Delete Project", comment: "Project services: destructive button that deletes the project."))
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("projectServices.delete")
            // Anchored to the button: on iOS 26 the dialog is a popover
            // pointing at the view it is attached to.
            .stackConfirmationDialog(
                StackConfirmation(
                    title: String(localized: "Delete this project?", comment: "Project services: delete confirmation title."),
                    message: String(localized: "Only the project goes away. Your apps, Firebase projects and accounts are not changed.", comment: "Project services: delete confirmation message."),
                    confirmTitle: String(localized: "Delete Project", comment: "Project services: destructive button that deletes the project."),
                    isDestructive: true,
                    confirmIdentifier: "projectServices.confirmDelete"
                ),
                isPresented: $coordinator.isConfirmingDelete,
                onConfirm: { Task { await viewModel.deleteProject() } }
            )
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if !state.isMissing {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    coordinator.presentAddLinks()
                } label: {
                    Label(String(localized: "Link app, project or repository", comment: "Project services: opens the linking step to add items."), systemImage: "plus")
                }
            }
        }
    }

    // MARK: - Bindings

    private func buildColorBinding() -> Binding<ProjectColor> {
        Binding(
            get: { viewModel.uiState.color },
            set: { color in Task { await viewModel.setColor(color) } }
        )
    }

    private func buildErrorBinding() -> Binding<Bool> {
        Binding(
            get: { viewModel.uiState.errorMessage != nil },
            set: { if !$0 { viewModel.uiState.errorMessage = nil } }
        )
    }
}
