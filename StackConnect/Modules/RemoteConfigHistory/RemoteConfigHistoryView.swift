import SwiftUI

// MARK: - Factory

@MainActor
struct RemoteConfigHistoryViewFactory {
    /// Takes the project and the account only, so any screen of the project
    /// can open it. Reading the history changes nothing outside it.
    static func build(project: FirebaseProjectModel, account: AccountModel) -> some View {
        RemoteConfigHistoryEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct RemoteConfigHistoryEntry: View {
    @StateObject private var viewModel: RemoteConfigHistoryViewModel

    init(project: FirebaseProjectModel, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: RemoteConfigHistoryViewModel(store: RemoteConfigHistoryStore(project: project, account: account)))
    }

    var body: some View {
        RemoteConfigHistoryView(viewModel: viewModel)
    }
}

// MARK: - View

/// The published versions of a project's Remote Config, grouped by day. Their
/// content is only read when one is opened: Google limits how many templates
/// can be read per minute.
struct RemoteConfigHistoryView<ViewModel: RemoteConfigHistoryViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL
    @State private var route: RemoteConfigHistoryRoute?

    private var state: RemoteConfigHistoryUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .googleAccessPrompt(state.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .remoteConfigHistoryDestination($route, store: viewModel.store)
            .navigationTitle(RemoteConfigHistoryCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .safeAreaInset(edge: .bottom) { buildCompareBar() }
            .trackScreen(.remoteConfigVersions)
            .task { await viewModel.loadIfNeeded() }
    }

    // MARK: - Comparing

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if state.isComparing {
                Button(String(localized: "Cancel")) { withAnimation { viewModel.setComparing(false) } }
                    .accessibilityIdentifier("remoteConfigHistory.cancelCompare")
            } else if state.canCompare {
                StackTrackedButton(RemoteConfigHistoryCopy.compare, button: .selectVersions, on: .remoteConfigVersions) {
                    withAnimation { viewModel.setComparing(true) }
                }
                .accessibilityIdentifier("remoteConfigHistory.compare")
            }
        }
    }

    @ViewBuilder
    private func buildCompareBar() -> some View {
        if let selection = state.selection {
            StackActionBar {
                StackTrackedButton(.compareVersions, on: .remoteConfigVersions) {
                    guard let comparison = state.comparison else { return }
                    route = .comparison(comparison.older, comparison.newer)
                } label: {
                    StackActionButtonLabel(title: compareTitle(selection.count), color: .accentColor,
                                           style: state.comparison == nil ? .disabled : .filled)
                }
                .buttonStyle(StackActionButtonStyle())
                .disabled(state.comparison == nil)
                .accessibilityIdentifier("remoteConfigHistory.compareSelected")
            }
        }
    }

    private func compareTitle(_ count: Int) -> String {
        if let comparison = state.comparison {
            return RemoteConfigHistoryCopy.compare(comparison.older.number, comparison.newer.number)
        }
        return count == 1 ? RemoteConfigHistoryCopy.chooseOneMore : RemoteConfigHistoryCopy.chooseTwo
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if let failure = state.failure {
            RemoteConfigFailureView(failure: failure, screenTitle: RemoteConfigHistoryCopy.title, project: state.project,
                                    account: state.account, screen: .remoteConfigVersions,
                                    onRetry: { Task { await viewModel.reload() } })
                .frame(maxHeight: .infinity)
        } else if !state.hasLoaded {
            buildPlaceholder()
        } else if state.neverPublished {
            ScrollView {
                StackMessageCard(systemImage: "clock.arrow.circlepath", title: RemoteConfigHistoryCopy.neverPublishedTitle,
                                 message: RemoteConfigHistoryCopy.neverPublishedMessage) {
                    buildConsoleButton(.primary)
                }
                .padding()
            }
            .refreshable { await viewModel.refresh() }
        } else {
            buildList()
        }
    }

    /// The shape of the list while it loads.
    private func buildPlaceholder() -> some View {
        List {
            Section {
                ForEach(0..<6, id: \.self) { _ in
                    RemoteConfigVersionLabel(version: RemoteConfigVersionInfo(number: "00", note: "Placeholder note"), isCurrent: false,
                                             detail: "Placeholder author")
                }
            }
            .redacted(reason: .placeholder)
        }
        .disabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Loading…"))
    }

    private func buildList() -> some View {
        List {
            if state.isComparing {
                Section {
                } footer: {
                    Text(RemoteConfigHistoryCopy.compareHint)
                }
            }
            ForEach(state.days) { day in
                Section {
                    ForEach(day.versions) { version in
                        buildRow(version)
                            .task { await viewModel.loadMoreIfNeeded(after: version) }
                    }
                } header: {
                    Text(RemoteConfigHistoryCopy.dayTitle(day.day))
                }
            }
            if state.hasOnlyOneVersion {
                buildOnlyVersionSection()
            }
            buildEndSection()
        }
        .refreshable { await viewModel.refresh() }
    }

    @ViewBuilder
    private func buildRow(_ version: RemoteConfigVersionInfo) -> some View {
        let label = RemoteConfigVersionLabel(version: version, isCurrent: viewModel.store.isCurrent(version),
                                             detail: RemoteConfigHistoryCopy.rowDetail(version))
        Group {
            if let selection = state.selection {
                RemoteConfigVersionChoiceRow(isSelected: selection.contains(version), onTap: { viewModel.toggleSelection(version) }) { label }
            } else {
                StackNavigationLink {
                    RemoteConfigVersionDetailViewFactory.build(version: version, store: viewModel.store)
                } label: {
                    label
                }
            }
        }
        .accessibilityIdentifier("remoteConfigHistory.version.\(version.number)")
    }

    private func buildOnlyVersionSection() -> some View {
        Section {
            StackMessageCard(systemImage: "clock.arrow.circlepath", title: RemoteConfigHistoryCopy.onlyVersionTitle,
                             message: RemoteConfigHistoryCopy.onlyVersionMessage) {
                if let version = state.versions.first {
                    RemoteConfigViewContentsButton(role: .primary, screen: .remoteConfigVersions) { route = .contents(version) }
                }
                buildConsoleButton(.secondary)
            }
        }
    }

    // MARK: - End of the list

    @ViewBuilder
    private func buildEndSection() -> some View {
        if state.pageFailed {
            Section {
                Label(RemoteConfigHistoryCopy.pageFailed, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                StackTrackedButton(String(localized: "Retry"), button: .loadMore, on: .remoteConfigVersions) {
                    Task { await viewModel.loadMore() }
                }
                .accessibilityIdentifier("remoteConfigHistory.retryPage")
            }
        } else if state.hasMore {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section {
            } footer: {
                Text(RemoteConfigHistoryCopy.retention)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder
    private func buildConsoleButton(_ role: StackMessageCardButtonRole) -> some View {
        if let url = viewModel.store.consoleURL {
            StackTrackedButton(RemoteConfigHistoryCopy.openConsole, button: .openFirebaseConsole, on: .remoteConfigVersions) {
                openURL(url)
            }
            .stackMessageCardButton(role)
        }
    }
}
