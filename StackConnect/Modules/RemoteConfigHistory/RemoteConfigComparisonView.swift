import SwiftUI

// MARK: - Factory

@MainActor
struct RemoteConfigComparisonViewFactory {
    /// In any order.
    static func build(_ first: RemoteConfigVersionInfo, _ second: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) -> some View {
        RemoteConfigComparisonEntry(first, second, store: store)
    }
}

// MARK: - Entry

private struct RemoteConfigComparisonEntry: View {
    @StateObject private var viewModel: RemoteConfigComparisonViewModel

    init(_ first: RemoteConfigVersionInfo, _ second: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) {
        _viewModel = StateObject(wrappedValue: RemoteConfigComparisonViewModel(first, second, store: store))
    }

    var body: some View {
        RemoteConfigComparisonView(viewModel: viewModel)
    }
}

// MARK: - View

/// Everything that differs between two versions, one line per change; each
/// line opens the whole change.
struct RemoteConfigComparisonView<ViewModel: RemoteConfigComparisonViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @State private var route: RemoteConfigHistoryRoute?
    @State private var showsPicker = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var state: RemoteConfigComparisonUiState { viewModel.uiState }

    var body: some View {
        buildSearchable()
            .googleAccessPrompt(state.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .remoteConfigHistoryDestination($route, store: viewModel.store)
            .navigationTitle(RemoteConfigHistoryCopy.comparisonTitle)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showsPicker) { buildPicker() }
            .trackScreen(.remoteConfigComparison)
            .task(id: state.pair) { await viewModel.load() }
    }

    @ViewBuilder
    private func buildPicker() -> some View {
        if case .side(_, let loaded, _) = state.failure {
            RemoteConfigVersionPicker(store: viewModel.store, excluded: loaded) { viewModel.replaceFailedSide(with: $0) }
        }
    }

    @ViewBuilder
    private func buildSearchable() -> some View {
        if state.diff?.isSearchable == true {
            buildList()
                .searchable(text: Binding(get: { state.query }, set: { viewModel.setQuery($0) }),
                            placement: .navigationBarDrawer(displayMode: .always),
                            prompt: Text(RemoteConfigHistoryCopy.searchChanges))
                .stackSearchFieldBehavior()
                .trackSearch(query: state.query, resultCount: state.visible.changeCount, on: .remoteConfigComparison)
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            buildHeader()
            if let failure = state.failure {
                Section { buildFailure(failure) }
            } else if let content = state.content {
                buildContent(content)
            } else if state.googleAccessPrompt == nil {
                RemoteConfigChangesPlaceholder()
            }
        }
    }

    // MARK: - Header

    private func buildHeader() -> some View {
        Section {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                buildSide(RemoteConfigHistoryCopy.from, state.older)
                Image(systemName: dynamicTypeSize.isAccessibilitySize ? "arrow.down" : "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                buildSide(RemoteConfigHistoryCopy.to, state.newer)
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("remoteConfigHistory.comparison")
        } footer: {
            Text(RemoteConfigHistoryCopy.comparisonNote)
        }
    }

    private func buildSide(_ title: String, _ version: RemoteConfigVersionInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: RemoteConfigHistoryCopy.number(version.number))
                .font(.title3.bold())
                .monospacedDigit()
            Text(RemoteConfigHistoryCopy.comparisonDetail(version, isCurrent: viewModel.store.isCurrent(version)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Failure

    @ViewBuilder
    private func buildFailure(_ failure: RemoteConfigComparisonUiState.Failure) -> some View {
        switch failure {
        case .both(let failure):
            RemoteConfigFailureView(failure: failure, screenTitle: RemoteConfigHistoryCopy.comparisonTitle, project: viewModel.store.project,
                                    account: viewModel.store.account, screen: .remoteConfigComparison,
                                    onRetry: { Task { await viewModel.retry() } }, onReloadList: { dismiss() })
        case .side(let version, let loaded, let failure):
            let canRetry = failure.reason != .versionExpired(version.number)
            StackMessageCard(systemImage: "exclamationmark.triangle", tint: .orange,
                             title: RemoteConfigHistoryCopy.sideFailedTitle(version.number),
                             message: RemoteConfigHistoryCopy.sentences([failure.message, RemoteConfigHistoryCopy.sideLoaded(loaded.number)])) {
                if canRetry {
                    StackTrackedButton(RemoteConfigHistoryCopy.retrySide(version.number), button: .tryAgain, on: .remoteConfigComparison) {
                        Task { await viewModel.retry() }
                    }
                    .stackMessageCardButton(.primary)
                    .accessibilityIdentifier("remoteConfigHistory.retrySide")
                }
                StackTrackedButton(RemoteConfigHistoryCopy.chooseAnother, button: .chooseVersion, on: .remoteConfigComparison) {
                    showsPicker = true
                }
                .stackMessageCardButton(canRetry ? .secondary : .primary)
                .accessibilityIdentifier("remoteConfigHistory.chooseAnother")
            }
            .trackErrorShown(failure.message, presentation: .fullScreen, category: failure.category)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent(_ content: RemoteConfigComparisonUiState.Content) -> some View {
        switch content {
        case .noChanges:
            Section {
                StackMessageCard(systemImage: "equal.circle", title: RemoteConfigHistoryCopy.sameContentTitle,
                                 message: RemoteConfigHistoryCopy.sameContentMessage) {
                    RemoteConfigViewContentsButton(role: .primary, screen: .remoteConfigComparison) { route = .contents(state.newer) }
                }
            }
        case .unrecognized(let value):
            Section {
                StackMessageCard(systemImage: "questionmark.circle", title: RemoteConfigHistoryCopy.unrecognizedTitle,
                                 message: RemoteConfigHistoryCopy.unrecognizedMessage) {
                    StackTrackedButton(RemoteConfigHistoryCopy.viewJSONDiff, button: .viewJSONDiff, on: .remoteConfigComparison) {
                        route = .value(value)
                    }
                    .stackMessageCardButton(.primary)
                }
            }
        case .changes(let diff):
            RemoteConfigSectionTitle(title: RemoteConfigChangeCopy.summary(diff), subtitle: nil)
            if state.visible.isEmpty {
                ContentUnavailableView.search(text: state.query)
                    .listRowBackground(Color.clear)
            } else {
                buildRows(state.visible)
            }
        }
    }

    @ViewBuilder
    private func buildRows(_ diff: RemoteConfigDiff) -> some View {
        if !diff.conditions.isEmpty || diff.conditionOrder != nil {
            Section(String(localized: "Conditions")) {
                if let order = diff.conditionOrder {
                    ForEach(order.moved) { moved in
                        buildRow(moved.name, RemoteConfigChangeCopy.priority(from: moved.from, to: moved.to), .reordered, .order(order))
                    }
                }
                ForEach(diff.conditions) { change in
                    buildRow(change.name, RemoteConfigChangeCopy.line(change), change.kind.badge, .condition(change))
                }
            }
        }
        if !diff.parameters.isEmpty {
            Section(String(localized: "Parameters")) {
                ForEach(diff.parameters) { change in
                    buildRow(change.name, RemoteConfigChangeCopy.line(change), change.kind.badge, .parameter(change))
                }
            }
        }
        if !diff.groups.isEmpty {
            Section(RemoteConfigChangeCopy.groups) {
                ForEach(diff.groups) { change in
                    buildRow(change.name, RemoteConfigChangeCopy.line(change), change.kind.badge, .group(change))
                }
            }
        }
    }
    /// `{name / detail} [badge] ›`.
    private func buildRow(_ name: String, _ detail: String, _ badge: StackChangeBadge.Kind,
                          _ change: RemoteConfigChangeDetailView.Change) -> some View {
        StackNavigationLink {
            RemoteConfigChangeDetailView(change: change, versions: RemoteConfigHistoryCopy.span(from: state.older, to: state.newer))
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    buildRowText(name, detail, nameLineLimit: 1)
                    Spacer(minLength: 0)
                    StackChangeBadge(kind: badge)
                }
                VStack(alignment: .leading, spacing: 4) {
                    buildRowText(name, detail, nameLineLimit: nil)
                    StackChangeBadge(kind: badge)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("remoteConfigHistory.change.\(name)")
    }

    private func buildRowText(_ name: String, _ detail: String, nameLineLimit: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name)
                .font(.subheadline.monospaced())
                .lineLimit(nameLineLimit)
                .fixedSize(horizontal: nameLineLimit != nil, vertical: false)
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    // The name alone decides whether the badge fits beside it.
                    .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - One change

/// One change of a comparison, whole: the card the version detail shows.
struct RemoteConfigChangeDetailView: View {

    enum Change {
        case parameter(RemoteConfigParameterChange)
        case condition(RemoteConfigConditionChange)
        case order(RemoteConfigConditionOrderChange)
        case group(RemoteConfigGroupChange)
    }

    let change: Change
    /// "#43 → #47".
    let versions: String
    @State private var value: RemoteConfigValueRoute?

    var body: some View {
        List {
            switch change {
            case .parameter(let change):
                RemoteConfigParameterChangeCard(change: change, context: RemoteConfigChangeContext(
                    versions: versions, screen: .remoteConfigChangeDetail, openValue: { value = $0 }
                ))
            case .condition(let change): RemoteConfigConditionChangeCard(change: change)
            case .order(let order): RemoteConfigConditionOrderCard(order: order)
            case .group(let change): RemoteConfigGroupChangeCard(change: change)
            }
        }
        .stackNavigationDestination(item: $value) { RemoteConfigValueViewFactory.build(route: $0) }
        .navigationTitle(Text(verbatim: versions))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.remoteConfigChangeDetail)
    }
}
