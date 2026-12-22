import APIProviderFirebase
import SwiftUI

// MARK: - Factory

@MainActor
struct RemoteConfigVersionContentsViewFactory {
    static func build(version: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) -> some View {
        RemoteConfigVersionContentsEntry(version: version, store: store)
    }
}

// MARK: - Entry

private struct RemoteConfigVersionContentsEntry: View {
    @StateObject private var viewModel: RemoteConfigVersionContentsViewModel

    init(version: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) {
        _viewModel = StateObject(wrappedValue: RemoteConfigVersionContentsViewModel(version: version, store: store))
    }

    var body: some View {
        RemoteConfigVersionContentsView(viewModel: viewModel)
    }
}

// MARK: - View

/// A version as it was published: its conditions in order and its parameters
/// by group. Nothing here can be edited.
struct RemoteConfigVersionContentsView<ViewModel: RemoteConfigVersionContentsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.dismiss) private var dismiss

    private var state: RemoteConfigVersionContentsUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .googleAccessPrompt(state.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .navigationTitle(RemoteConfigHistoryCopy.contentsTitle(state.version.number))
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(.remoteConfigVersionContents)
            .task { await viewModel.load() }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let failure = state.failure {
            RemoteConfigFailureView(failure: failure, screenTitle: RemoteConfigHistoryCopy.title, project: viewModel.store.project,
                                    account: viewModel.store.account, screen: .remoteConfigVersionContents,
                                    onRetry: { Task { await viewModel.retry() } },
                                    onReloadList: {
                                        Task {
                                            await viewModel.reloadList()
                                            dismiss()
                                        }
                                    })
                .frame(maxHeight: .infinity)
        } else if let contents = state.contents, let visible = state.visible {
            buildList(contents, visible: visible)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func buildList(_ contents: RemoteConfigContents, visible: RemoteConfigContents) -> some View {
        List {
            Section {
            } footer: {
                Text(RemoteConfigHistoryCopy.contentsNote(state.version.date))
            }
            if contents.isEmpty {
                Text(RemoteConfigHistoryCopy.emptyContents)
                    .foregroundStyle(.secondary)
            } else if visible.isEmpty {
                ContentUnavailableView.search(text: state.query)
                    .listRowBackground(Color.clear)
            } else {
                RemoteConfigContentsSections(contents: visible, version: state.version)
            }
        }
        .searchable(text: Binding(get: { state.query }, set: { viewModel.setQuery($0) }),
                    placement: .navigationBarDrawer(displayMode: .always), prompt: Text(RemoteConfigHistoryCopy.searchChanges))
        .stackSearchFieldBehavior()
        .trackSearch(query: state.query, resultCount: visible.conditions.count + visible.parameterCount, on: .remoteConfigVersionContents)
    }
}

// MARK: - Sections

/// The conditions in order and the parameters by group, as `List` sections;
/// a parameter opens everything it holds.
struct RemoteConfigContentsSections: View {

    let contents: RemoteConfigContents
    let version: RemoteConfigVersionInfo

    var body: some View {
        if !contents.conditions.isEmpty {
            Section(RemoteConfigHistoryCopy.conditionsInOrder) {
                ForEach(contents.conditions, id: \.priority) { item in
                    buildRow(title: "\(item.priority) · \(item.condition.name)", detail: item.condition.expression ?? "")
                        .accessibilityElement(children: .combine)
                }
            }
        }
        ForEach(contents.groups) { group in
            Section {
                ForEach(group.parameters) { parameter in
                    StackNavigationLink {
                        RemoteConfigVersionParameterView(parameter: parameter, version: version)
                    } label: {
                        buildRow(title: parameter.name, detail: RemoteConfigChangeCopy.summary(parameter))
                    }
                    .accessibilityIdentifier("remoteConfigHistory.contents.\(parameter.name)")
                }
            } header: {
                Text(group.name ?? RemoteConfigChangeCopy.noGroup)
            } footer: {
                if !group.description.isEmpty { Text(verbatim: group.description) }
            }
        }
    }

    private func buildRow(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(.subheadline.monospaced())
            Text(verbatim: detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }
}

// MARK: - Parameter

/// Everything one parameter of a version holds, to read.
struct RemoteConfigVersionParameterView: View {

    let parameter: RemoteConfigContents.Parameter
    let version: RemoteConfigVersionInfo
    @State private var value: RemoteConfigValueRoute?

    var body: some View {
        List {
            Section {
                RemoteConfigParameterContent(
                    name: parameter.name, content: parameter.content, side: .neutral,
                    context: RemoteConfigChangeContext(versions: RemoteConfigHistoryCopy.number(version.number),
                                                       screen: .remoteConfigVersionParameter, openValue: { value = $0 })
                )
                .padding(.vertical, 4)
            } footer: {
                Text(RemoteConfigHistoryCopy.contentsNote(version.date))
            }
        }
        .stackNavigationDestination(item: $value) { RemoteConfigValueViewFactory.build(route: $0) }
        .navigationTitle(Text(verbatim: parameter.name))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.remoteConfigVersionParameter)
    }
}
