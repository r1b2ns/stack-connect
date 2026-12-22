import SwiftUI

// MARK: - Factory

@MainActor
struct RemoteConfigVersionDetailViewFactory {
    static func build(version: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) -> some View {
        RemoteConfigVersionDetailEntry(version: version, store: store)
    }
}

// MARK: - Entry

private struct RemoteConfigVersionDetailEntry: View {
    @StateObject private var viewModel: RemoteConfigVersionDetailViewModel

    init(version: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) {
        _viewModel = StateObject(wrappedValue: RemoteConfigVersionDetailViewModel(version: version, store: store))
    }

    var body: some View {
        RemoteConfigVersionDetailView(viewModel: viewModel, store: viewModel.store)
    }
}

// MARK: - View

/// One published version: who, when and what it changed for users, compared
/// with the version before it. Read-only.
struct RemoteConfigVersionDetailView<ViewModel: RemoteConfigVersionDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    /// Its list changes as pages are read or a version expires.
    @ObservedObject var store: RemoteConfigHistoryStore
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var route: RemoteConfigHistoryRoute?
    @State private var showsPicker = false

    private var state: RemoteConfigVersionDetailUiState { viewModel.uiState }
    private var version: RemoteConfigVersionInfo { state.version }

    var body: some View {
        buildSearchable()
            .googleAccessPrompt(state.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .remoteConfigHistoryDestination($route, store: store)
            .navigationTitle(RemoteConfigHistoryCopy.versionTitle(version.number))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .toast(message: $viewModel.uiState.toastMessage)
            .sheet(isPresented: $showsPicker) {
                RemoteConfigVersionPicker(store: store, excluded: version) { route = .comparison(version, $0) }
            }
            .trackScreen(.remoteConfigVersionDetail)
            .task(id: version.number) { await viewModel.load() }
    }

    /// The search field only shows with enough changes to search.
    @ViewBuilder
    private func buildSearchable() -> some View {
        if state.diff?.isSearchable == true {
            buildList()
                .searchable(text: Binding(get: { state.query }, set: { viewModel.setQuery($0) }),
                            placement: .navigationBarDrawer(displayMode: .always),
                            prompt: Text(RemoteConfigHistoryCopy.searchChanges))
                .stackSearchFieldBehavior()
                .trackSearch(query: state.query, resultCount: state.visible.changeCount, on: .remoteConfigVersionDetail)
        } else {
            buildList()
        }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            StackTrackedButton(.newerVersion, on: .remoteConfigVersionDetail) {
                viewModel.showNewer()
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(store.next(of: version) == nil)
            .accessibilityLabel(RemoteConfigHistoryCopy.newerVersion)
            .accessibilityIdentifier("remoteConfigHistory.newer")

            StackTrackedButton(.olderVersion, on: .remoteConfigVersionDetail) {
                Task { await viewModel.showOlder() }
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(state.isFindingOlder || !hasOlder)
            .accessibilityLabel(RemoteConfigHistoryCopy.olderVersion)
            .accessibilityIdentifier("remoteConfigHistory.older")

            Menu {
                buildCompareActions()
                StackTrackedButton(.viewContents, on: .remoteConfigVersionDetail) {
                    route = .contents(version)
                } label: {
                    Label(RemoteConfigHistoryCopy.viewContents, systemImage: "doc.text")
                }
                if let url = store.consoleURL {
                    StackTrackedButton(.openFirebaseConsole, on: .remoteConfigVersionDetail) {
                        openURL(url)
                    } label: {
                        Label(RemoteConfigHistoryCopy.openConsole, systemImage: "arrow.up.forward.square")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(String(localized: "More"))
            .accessibilityIdentifier("remoteConfigHistory.menu")
        }
    }

    private var hasOlder: Bool {
        store.hasMore || store.versions.contains { $0.isOlder(than: version) }
    }

    // MARK: - Comparing

    private var canCompare: Bool { store.versions.count > 1 && state.failure == nil }

    @ViewBuilder
    private func buildCompareActions() -> some View {
        if canCompare {
            if let current = store.current, !store.isCurrent(version) {
                StackTrackedButton(.compareWithCurrent, on: .remoteConfigVersionDetail) {
                    route = .comparison(version, current)
                } label: {
                    Label(RemoteConfigHistoryCopy.compareWithCurrent, systemImage: "arrow.left.arrow.right")
                }
            }
            StackTrackedButton(.chooseVersion, on: .remoteConfigVersionDetail) {
                showsPicker = true
            } label: {
                Label(RemoteConfigHistoryCopy.compareWithAnother, systemImage: "list.bullet")
            }
        }
    }

    /// "Compare With…" and "View Contents", side by side.
    private func buildActions() -> some View {
        Section {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buildActionButtons() }
                VStack(spacing: 10) { buildActionButtons() }
            }
            .buttonStyle(.borderless)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        .listSectionSpacing(10)
    }

    @ViewBuilder
    private func buildActionButtons() -> some View {
        if canCompare {
            Menu {
                buildCompareActions()
            } label: {
                RemoteConfigCardButtonLabel(title: RemoteConfigHistoryCopy.compareWith)
            }
            .accessibilityIdentifier("remoteConfigHistory.compareWith")
        }
        StackTrackedButton(.viewContents, on: .remoteConfigVersionDetail) {
            route = .contents(version)
        } label: {
            RemoteConfigCardButtonLabel(title: RemoteConfigHistoryCopy.viewContents)
        }
        .accessibilityIdentifier("remoteConfigHistory.headerContents")
    }

    // MARK: - Content

    private func buildList() -> some View {
        List {
            buildHeader()
            if state.failure == nil { buildActions() }
            if let failure = state.failure {
                Section {
                    RemoteConfigFailureView(failure: failure, screenTitle: RemoteConfigHistoryCopy.title, project: store.project,
                                            account: store.account, screen: .remoteConfigVersionDetail,
                                            onRetry: { Task { await viewModel.retry() } },
                                            onReloadList: {
                                                Task {
                                                    await viewModel.reloadList()
                                                    dismiss()
                                                }
                                            })
                }
            } else if let content = state.content {
                buildContent(content)
            } else if state.googleAccessPrompt == nil {
                RemoteConfigChangesPlaceholder()
            }
        }
    }

    private func buildHeader() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                RemoteConfigVersionLabel(version: version, isCurrent: store.isCurrent(version),
                                         detail: RemoteConfigHistoryCopy.headerDetail(version), numberFont: .title2.bold())
                if case .serviceAccount(let email) = version.author {
                    Text(verbatim: email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if version.isForced {
                    Text(RemoteConfigHistoryCopy.forcedNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("remoteConfigHistory.header")
            buildRollbackNote()
        }
    }

    @ViewBuilder
    private func buildRollbackNote() -> some View {
        if version.isRollback, let source = version.rollbackSource, case .changes(let base, _) = state.content {
            VStack(alignment: .leading, spacing: 4) {
                Text(RemoteConfigHistoryCopy.rollbackNote(source: source, base: base.number))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let target = store.version(number: source) {
                    StackTrackedButton(RemoteConfigHistoryCopy.openVersion(source), button: .openVersion, on: .remoteConfigVersionDetail) {
                        viewModel.show(target)
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 32)
                    .accessibilityIdentifier("remoteConfigHistory.rollbackSource")
                }
            }
        }
    }

    @ViewBuilder
    private func buildContent(_ content: RemoteConfigVersionDetailUiState.Content) -> some View {
        switch content {
        case .changes(let base, let diff):
            buildChanges(diff, base: base)
        case .noChanges(let base):
            buildMessage("equal.circle", RemoteConfigHistoryCopy.noChangesTitle, RemoteConfigHistoryCopy.noChangesMessage(base.number)) {
                buildContentsButton(.primary)
            }
        case .noEarlierVersion:
            buildMessage("clock.arrow.circlepath", RemoteConfigHistoryCopy.noEarlierTitle, RemoteConfigHistoryCopy.noEarlierMessage) {
                if let current = store.current, !store.isCurrent(version) {
                    StackTrackedButton(RemoteConfigHistoryCopy.compareWithCurrent, button: .compareWithCurrent, on: .remoteConfigVersionDetail) {
                        route = .comparison(version, current)
                    }
                    .stackMessageCardButton(.primary)
                    .accessibilityIdentifier("remoteConfigHistory.compareWithCurrent")
                    buildContentsButton(.secondary)
                } else {
                    buildContentsButton(.primary)
                }
            }
        case .unrecognized(_, let value):
            buildMessage("questionmark.circle", RemoteConfigHistoryCopy.unrecognizedTitle, RemoteConfigHistoryCopy.unrecognizedMessage) {
                StackTrackedButton(RemoteConfigHistoryCopy.viewJSONDiff, button: .viewJSONDiff, on: .remoteConfigVersionDetail) {
                    route = .value(value)
                }
                .stackMessageCardButton(.primary)
                .accessibilityIdentifier("remoteConfigHistory.viewJSONDiff")
            }
        case .firstVersion(let contents):
            RemoteConfigSectionTitle(title: RemoteConfigHistoryCopy.firstVersionTitle, subtitle: nil)
            RemoteConfigContentsSections(contents: contents, version: version)
        }
    }

    private func buildMessage(_ systemImage: String, _ title: String, _ message: String,
                              @ViewBuilder actions: @escaping () -> some View) -> some View {
        Section {
            StackMessageCard(systemImage: systemImage, title: title, message: message, actions: actions)
        }
    }

    private func buildContentsButton(_ role: StackMessageCardButtonRole) -> some View {
        RemoteConfigViewContentsButton(role: role, screen: .remoteConfigVersionDetail) { route = .contents(version) }
    }

    @ViewBuilder
    private func buildChanges(_ diff: RemoteConfigDiff, base: RemoteConfigVersionInfo) -> some View {
        RemoteConfigSectionTitle(title: RemoteConfigHistoryCopy.changesSince(base.number), subtitle: RemoteConfigChangeCopy.summary(diff))
        if !state.filters.isEmpty {
            Section {
                StackFilterChips(items: state.filters, selection: state.filter,
                                 title: { RemoteConfigChangeCopy.filter($0, count: state.filterCounts[$0] ?? 0) },
                                 onSelect: { viewModel.setFilter($0) },
                                 identifier: { "remoteConfigHistory.filter.\($0.rawValue)" })
            }
            .listSectionSpacing(8)
        }
        if state.visible.isEmpty {
            ContentUnavailableView.search(text: state.query)
                .listRowBackground(Color.clear)
        } else {
            RemoteConfigChangeSections(diff: state.visible, context: RemoteConfigChangeContext(
                versions: RemoteConfigHistoryCopy.span(from: base, to: version), screen: .remoteConfigVersionDetail,
                openValue: { route = .value($0) }
            ))
        }
    }
}

// MARK: - Pieces

/// A white button of the header, as wide as it can be.
private struct RemoteConfigCardButtonLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(.tint)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// A big title and a line under it, between the cards of a `List`.
struct RemoteConfigSectionTitle: View {
    let title: String
    let subtitle: String?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
        .listSectionSpacing(8)
    }
}

/// The shape of the changes while they load.
struct RemoteConfigChangesPlaceholder: View {
    var body: some View {
        ForEach(0..<3, id: \.self) { _ in
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "placeholder_parameter").font(.headline)
                    Text(verbatim: "Placeholder of a value")
                    Text(verbatim: "Placeholder of another value")
                }
                .redacted(reason: .placeholder)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Loading…"))
    }
}
