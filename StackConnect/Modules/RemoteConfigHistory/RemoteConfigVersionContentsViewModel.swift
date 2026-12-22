import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigVersionContentsViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigVersionContentsUiState { get }
    var store: RemoteConfigHistoryStore { get }
    func load() async
    func retry() async
    func setQuery(_ query: String)
    func resolveGoogleAccess() async
    func reloadList() async
}

// MARK: - UiState

struct RemoteConfigVersionContentsUiState {
    let version: RemoteConfigVersionInfo
    fileprivate(set) var contents: RemoteConfigContents?
    /// What `query` keeps of it.
    fileprivate(set) var visible: RemoteConfigContents?
    fileprivate(set) var query = ""
    var failure: RemoteConfigLoadFailure?
    var googleAccessPrompt: GoogleAccessPrompt?
}

// MARK: - Implementation

/// A published version's whole template, to read.
@MainActor
final class RemoteConfigVersionContentsViewModel: RemoteConfigVersionContentsViewModelProtocol {

    @Published private(set) var uiState: RemoteConfigVersionContentsUiState
    let store: RemoteConfigHistoryStore

    init(version: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) {
        self.store = store
        uiState = RemoteConfigVersionContentsUiState(version: version)
    }

    func load() async {
        guard uiState.contents == nil, uiState.failure == nil else { return }
        uiState.googleAccessPrompt = store.promptBeforeLoading()
        guard uiState.googleAccessPrompt == nil else { return }
        do {
            let template = try await store.snapshot(of: uiState.version).template
            let contents = await Task.detached(priority: .userInitiated) { RemoteConfigContents(template: template) }.value
            uiState.contents = contents
            uiState.visible = contents.filtered(query: uiState.query)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            switch store.problem(for: error) {
            case .access(let prompt): uiState.googleAccessPrompt = prompt
            case .failure(let failure): uiState.failure = failure
            }
        }
    }

    func retry() async {
        uiState.failure = nil
        await load()
    }

    func setQuery(_ query: String) {
        guard query != uiState.query else { return }
        uiState.query = query
        uiState.visible = uiState.contents?.filtered(query: query)
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt else { return }
        guard await store.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await load()
    }

    func reloadList() async {
        do {
            try await store.reload()
        } catch {
            _ = store.problem(for: error)
        }
    }
}
