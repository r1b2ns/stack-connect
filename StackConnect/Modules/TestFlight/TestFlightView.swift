import SwiftUI

// MARK: - Factory

@MainActor
struct TestFlightViewFactory {
    static func build(appId: String, account: AccountModel) -> some View {
        TestFlightEntryView(appId: appId, account: account)
    }
}

// MARK: - Entry

private struct TestFlightEntryView: View {
    let appId: String
    let account: AccountModel

    @StateObject private var viewModel: TestFlightViewModel

    init(appId: String, account: AccountModel) {
        self.appId = appId
        self.account = account
        _viewModel = StateObject(wrappedValue: TestFlightViewModel(appId: appId, account: account))
    }

    var body: some View {
        TestFlightView(viewModel: viewModel)
    }
}

// MARK: - View

struct TestFlightView<ViewModel: TestFlightViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "TestFlight"))
            .trackScreen(.testFlight)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .stackSearchable(
                text: $viewModel.uiState.searchQuery,
                prompt: String(localized: "Search groups or builds"),
                resultCount: viewModel.uiState.searchResultCount,
                on: .testFlight
            )
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .sheet(isPresented: $viewModel.uiState.showCreateGroup) {
                CreateBetaGroupSheet(
                    isCreating: viewModel.uiState.isCreatingGroup
                ) { name, isInternal, hasAccessToAllBuilds in
                    Task {
                        await viewModel.createGroup(
                            name: name,
                            isInternal: isInternal,
                            hasAccessToAllBuilds: hasAccessToAllBuilds
                        )
                    }
                } onCancel: {
                    viewModel.uiState.showCreateGroup = false
                }
            }
            .alert(
                String(localized: "Delete Group"),
                isPresented: Binding(
                    get: { viewModel.uiState.confirmDelete != nil },
                    set: { if !$0 { viewModel.uiState.confirmDelete = nil } }
                )
            ) {
                Button(String(localized: "Delete"), role: .destructive) {
                    if let group = viewModel.uiState.confirmDelete {
                        Task { await viewModel.deleteGroup(group) }
                    }
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .testFlight, role: .cancel) {}
            } message: {
                if let group = viewModel.uiState.confirmDelete {
                    Text("Are you sure you want to delete the group \"\(group.name)\"?")
                }
            }
            .toast(message: $viewModel.uiState.toastMessage)
            .stackExpireBuildAlerts(
                confirmBuild: $viewModel.uiState.confirmExpireBuild,
                expireError: $viewModel.uiState.expireError,
                isExpiring: viewModel.uiState.isExpiringBuild,
                on: .testFlight
            ) { build in
                Task { await viewModel.expireBuild(build) }
            }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.groups.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.uiState.error, viewModel.uiState.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            }
        } else {
            buildList()
        }
    }

    private func buildEmptyState() -> some View {
        ContentUnavailableView {
            Label(String(localized: "No Beta Groups"), systemImage: "airplane")
        } description: {
            Text("Create a beta group to start testing with TestFlight.")
        }
        .listRowBackground(Color.clear)
    }

    private func buildList() -> some View {
        List {
            if viewModel.uiState.showsAllBuilds {
                buildAllBuildsSection()
            }

            if viewModel.uiState.showsFeedback {
                buildFeedbackSection()
            }

            if viewModel.uiState.isEmpty {
                buildEmptyState()
            } else if viewModel.uiState.isSearching && viewModel.uiState.searchResultCount == 0 {
                ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
                    .listRowBackground(Color.clear)
            }

            if !viewModel.uiState.internalGroups.isEmpty {
                buildGroupSection(
                    title: String(localized: "Internal Testing"),
                    icon: "lock.fill",
                    groups: viewModel.uiState.internalGroups
                )
            }

            if !viewModel.uiState.externalGroups.isEmpty {
                buildGroupSection(
                    title: String(localized: "External Testing"),
                    icon: "globe",
                    groups: viewModel.uiState.externalGroups
                )
            }

            if !viewModel.uiState.buildsByPlatform.isEmpty {
                buildBuildsSection()
            }
        }
    }

    // MARK: - All Builds

    /// The "All Builds" entry, like App Store Connect's TestFlight sidebar:
    /// every build of the app across platforms, grouped by version.
    private func buildAllBuildsSection() -> some View {
        Section {
            StackTrackedButton(.allBuilds, on: .testFlight) {
                homeCoordinator.navigateToAllBuilds(
                    appId: viewModel.uiState.appId,
                    account: viewModel.uiState.account
                )
            } label: {
                StackListRow(icon: "square.stack.3d.up.fill", iconColor: .blue, title: String(localized: "All Builds"), isNew: true)
            }
            .foregroundStyle(.primary)
        }
    }

    // MARK: - Feedback

    /// "Crash Feedback" and "Screenshot Feedback", like App Store Connect's
    /// TestFlight sidebar: what testers sent from the TestFlight app.
    private func buildFeedbackSection() -> some View {
        Section(String(localized: "Feedback", comment: "TestFlight: section with the Crash Feedback and Screenshot Feedback entries.")) {
            ForEach(BetaFeedbackKind.allCases, id: \.self) { kind in
                StackTrackedButton(kind.entryButton, on: .testFlight) {
                    homeCoordinator.navigateToTestFlightFeedback(
                        kind: kind,
                        appId: viewModel.uiState.appId,
                        account: viewModel.uiState.account
                    )
                } label: {
                    StackListRow(icon: kind.icon, iconColor: kind == .crash ? .red : .blue, title: kind.title, isNew: true)
                }
                .foregroundStyle(.primary)
            }
        }
    }

    // MARK: - Group Section

    private func buildGroupSection(title: String, icon: String, groups: [BetaGroupModel]) -> some View {
        Section {
            ForEach(groups) { group in
                StackTrackedButton(.betaGroup, on: .testFlight) {
                    homeCoordinator.navigateToBetaGroupDetail(group: group, appId: viewModel.uiState.appId, account: viewModel.uiState.account)
                } label: {
                    buildGroupRow(group)
                }
                .foregroundStyle(.primary)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if viewModel.uiState.account.canDelete(.testFlight) {
                        StackTrackedButton(.delete, on: .testFlight, role: .destructive) {
                            viewModel.uiState.confirmDelete = group
                        } label: {
                            Label(String(localized: "Delete"), systemImage: "trash")
                        }
                    }
                }
            }
        } header: {
            Label(title, systemImage: icon)
        }
    }

    private func buildGroupRow(_ group: BetaGroupModel) -> some View {
        HStack(spacing: 12) {
            Image(systemName: group.isInternalGroup ? "lock.shield.fill" : "globe")
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(group.isInternalGroup ? Color.blue : Color.green)
                .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.body)
                    .fontWeight(.medium)

                HStack(spacing: 12) {
                    Label("\(group.testerCount ?? 0)", systemImage: "person.2.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if group.isPublicLinkEnabled {
                        Label(String(localized: "Public Link"), systemImage: "link")
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Builds Section

    @ViewBuilder
    private func buildBuildsSection() -> some View {
        ForEach(viewModel.uiState.buildsByPlatform, id: \.platform) { group in
            buildPlatformSection(group)
        }
    }

    private func buildPlatformSection(_ group: PlatformBuildGroup) -> some View {
        Section {
            ForEach(group.builds.prefix(5)) { build in
                StackTrackedButton(.build, on: .testFlight) {
                    homeCoordinator.navigateToBuildDetail(
                        build: build,
                        appId: viewModel.uiState.appId,
                        account: viewModel.uiState.account
                    )
                } label: {
                    StackBuildRow(build: build)
                }
                .foregroundStyle(.primary)
                .stackExpireBuildSwipeAction(
                    build: build,
                    account: viewModel.uiState.account,
                    on: .testFlight
                ) {
                    viewModel.uiState.confirmExpireBuild = build
                }
            }

            if group.builds.count > 5 {
                StackTrackedButton(.seeMore, on: .testFlight) {
                    homeCoordinator.navigateToPlatformBuildsList(
                        appId: viewModel.uiState.appId,
                        platform: group.platform,
                        account: viewModel.uiState.account
                    )
                } label: {
                    HStack {
                        Text(String(localized: "See More"))
                            .font(.body)
                            .fontWeight(.medium)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.tint)
            }
        } header: {
            Label(BuildPlatform.label(for: group.platform), systemImage: BuildPlatform.icon(for: group.platform))
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if viewModel.uiState.account.canAdd(.testFlight) {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(.add, on: .testFlight) {
                    viewModel.uiState.showCreateGroup = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "New Beta Group"))
            }
        }
    }
}

// MARK: - Create Beta Group Sheet

struct CreateBetaGroupSheet: View {

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isInternal = false
    @State private var hasAccessToAllBuilds = false

    let isCreating: Bool
    let onCreate: (String, Bool, Bool) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "Group Name"), text: $name)
                        .autocorrectionDisabled()
                } header: {
                    Text("Name")
                }

                Section {
                    Toggle(String(localized: "Internal Group"), isOn: $isInternal)
                } footer: {
                    Text(isInternal
                         ? "Internal testers are members of your App Store Connect team. Up to 100 testers."
                         : "External testers are invited via email or public link. Up to 10,000 testers. Requires Beta App Review."
                    )
                }

                if isInternal {
                    Section {
                        Toggle(String(localized: "Enable automatic distribution"), isOn: $hasAccessToAllBuilds)
                    } footer: {
                        Text("Automatically distribute new builds for this app to testers in this group. This setting can only be changed in App Store Connect (web) after the group is created.")
                    }
                }
            }
            .navigationTitle(String(localized: "New Beta Group"))
            .trackScreen(.createBetaGroup)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isCreating)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .createBetaGroup) {
                        dismiss()
                        onCancel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isCreating {
                        ProgressView()
                    } else {
                        Button(String(localized: "Create")) {
                            onCreate(
                                name.trimmingCharacters(in: .whitespaces),
                                isInternal,
                                isInternal ? hasAccessToAllBuilds : false
                            )
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }
}
