import SwiftUI

// MARK: - Factory

@MainActor
struct StackProjectViewFactory {
    /// One project (flag `projects`): its items grouped by store.
    static func build(projectId: UUID) -> some View {
        StackProjectEntry(projectId: projectId)
    }
}

// MARK: - Entry

private struct StackProjectEntry: View {
    @StateObject private var coordinator = StackProjectCoordinator()
    @StateObject private var viewModel: StackProjectViewModel

    init(projectId: UUID) {
        _viewModel = StateObject(wrappedValue: StackProjectViewModel(projectId: projectId))
    }

    var body: some View {
        StackProjectView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// The project's items in the accounts list's layout: one collapsible section
/// per store (App Store Connect, Google Play, Firebase, then Code for GitHub,
/// GitLab and Azure DevOps). A row opens the item's own screen; the menu
/// edits or deletes the project.
struct StackProjectView<ViewModel: StackProjectViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: StackProjectCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics

    private var state: StackProjectUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(state.title)
            .navigationBarTitleDisplayMode(.large)
            .trackScreen(.projectDetail)
            .toolbar { buildToolbar() }
            .task { await viewModel.load() }
            .sheet(item: $coordinator.editorMode) { mode in
                StackProjectEditorViewFactory.build(mode: mode) { _ in
                    coordinator.dismissEditor()
                }
            }
            .sheet(isPresented: $coordinator.isLinkingItems) {
                StackProjectItemPickerViewFactory.buildModal(makeViewModel: viewModel.makePickerViewModel)
            }
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.isMissing {
            ContentUnavailableView(
                String(localized: "Project Not Found", comment: "Projects: the project on screen was deleted."),
                systemImage: "questionmark.folder"
            )
        } else if state.showsEmptyState {
            VStack(spacing: 0) {
                if let description = state.projectDescription {
                    buildDescription(description)
                        .padding(.horizontal, 20)
                        .padding(.top, 4)
                }
                buildEmptyState()
            }
        } else {
            buildList()
        }
    }

    private func buildEmptyState() -> some View {
        StackEmptyStateView(
            systemImage: "link",
            title: String(localized: "No Linked Items", comment: "Projects: empty state title of a project without items."),
            message: String(localized: "Link the apps, Firebase projects and repositories of this project to open them from here.",
                            comment: "Projects: empty state message of a project without items."),
            actionTitle: String(localized: "Link Items", comment: "Projects: opens the picker of the apps, Firebase projects and repositories to link to a project.")
        ) {
            analytics.track(.buttonTap(.linkItems, on: .projectDetail))
            coordinator.presentLinkItems()
        }
        .accessibilityIdentifier("project.linkItems")
    }

    private func buildList() -> some View {
        List {
            if let description = state.projectDescription {
                Section {
                    buildDescription(description)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                        .listRowBackground(Color.clear)
                }
            }
            if !state.favorites.isEmpty {
                buildFavoritesSection()
            }
            ForEach(state.groups) { group in
                Section(isExpanded: Binding(
                    get: { state.isExpanded(group) },
                    set: { viewModel.setGroup(group.id, expanded: $0) }
                )) {
                    ForEach(group.items) { item in
                        buildRow(item)
                    }
                } header: {
                    StackAccountGroupHeader(projectGroup: group, isExpanded: state.isExpanded(group)) {
                        withAnimation { viewModel.setGroup(group.id, expanded: !state.isExpanded(group)) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// Favorites, on top, collapsible like the store sections.
    private func buildFavoritesSection() -> some View {
        let id = StackProjectUiState.favoritesSectionId
        return Section(isExpanded: Binding(
            get: { state.isFavoritesExpanded },
            set: { viewModel.setGroup(id, expanded: $0) }
        )) {
            ForEach(state.favorites) { item in
                buildRow(item)
            }
        } header: {
            StackAccountGroupHeader(projectFavoritesCount: state.favorites.count, isExpanded: state.isFavoritesExpanded) {
                withAnimation { viewModel.setGroup(id, expanded: !state.isFavoritesExpanded) }
            }
        }
    }

    /// The project's description, under the large title.
    private func buildDescription(_ description: String) -> some View {
        Text(description)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("project.description")
    }

    private func buildRow(_ item: StackProjectResolvedItem) -> some View {
        StackTrackedButton(.projectItem, on: .projectDetail) {
            if let route = viewModel.route(for: item) {
                homeCoordinator.push(route)
            }
        } label: {
            StackProjectItemRow(item: item, isFavorite: state.isFavorite(item))
        }
        .foregroundStyle(.primary)
        .disabled(item.route == nil)
        .accessibilityIdentifier("project.item")
        // Swipe left: Remove at the trailing edge (first = outermost, the
        // full swipe), then Favorite / Unfavorite, as in the app lists.
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            buildRemoveButton(item)
            buildFavoriteButton(item)
        }
        .contextMenu {
            buildFavoriteButton(item)
            buildRemoveButton(item)
        }
    }

    /// Favorite / Unfavorite (the view model tracks the tap).
    private func buildFavoriteButton(_ item: StackProjectResolvedItem) -> some View {
        let isFavorite = state.isFavorite(item)
        return Button {
            Task { await viewModel.toggleFavorite(item) }
        } label: {
            Label(isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                  systemImage: isFavorite ? "star.slash.fill" : "star.fill")
        }
        .tint(.yellow)
        .accessibilityIdentifier(isFavorite ? "project.unfavorite" : "project.favorite")
    }

    /// Unlinks the item from the project, at once (the view model tracks the tap).
    private func buildRemoveButton(_ item: StackProjectResolvedItem) -> some View {
        Button(role: .destructive) {
            Task { await viewModel.remove(item) }
        } label: {
            Label(String(localized: "Remove"), systemImage: "minus.circle")
        }
        .accessibilityIdentifier("project.remove")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if let project = state.project {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    StackTrackedButton(.edit, on: .projectDetail) {
                        coordinator.presentEdit(project)
                    } label: {
                        Label(String(localized: "Edit Project", comment: "Projects: title of the sheet that renames a project and changes its items."),
                              systemImage: "pencil")
                    }
                    .accessibilityIdentifier("project.edit")

                    StackTrackedButton(.delete, on: .projectDetail, role: .destructive) {
                        viewModel.requestDelete()
                    } label: {
                        Label(String(localized: "Delete Project", comment: "Projects: confirms deleting a project."), systemImage: "trash")
                    }
                    .accessibilityIdentifier("project.delete")
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(String(localized: "Project Settings", comment: "Projects: VoiceOver label of the project screen's menu (edit, delete)."))
                .accessibilityIdentifier("project.menu")
                .stackConfirmationDialog(
                    state.deleteConfirmation,
                    isPresented: Binding(
                        get: { viewModel.uiState.isConfirmingDelete },
                        set: { if !$0 { viewModel.cancelDelete() } }
                    )
                ) {
                    Task {
                        if await viewModel.confirmDelete() {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
