import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigComparisonViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigComparisonUiState { get }
    var store: RemoteConfigHistoryStore { get }
    func load() async
    /// Loads what failed again; what was loaded stays in memory.
    func retry() async
    /// Compares `version` instead of the one that failed.
    func replaceFailedSide(with version: RemoteConfigVersionInfo)
    func setQuery(_ query: String)
    func resolveGoogleAccess() async
}

// MARK: - UiState

struct RemoteConfigComparisonUiState {

    enum Content: Equatable {
        case noChanges
        /// Only something the app doesn't know differs: the raw JSON's diff.
        case unrecognized(RemoteConfigValueRoute)
        case changes(RemoteConfigDiff)
    }

    enum Failure: Equatable {
        /// Only one of the two versions couldn't be loaded.
        case side(RemoteConfigVersionInfo, loaded: RemoteConfigVersionInfo, RemoteConfigLoadFailure)
        case both(RemoteConfigLoadFailure)
    }

    fileprivate(set) var older: RemoteConfigVersionInfo
    fileprivate(set) var newer: RemoteConfigVersionInfo
    fileprivate(set) var content: Content?
    /// The changes `query` keeps.
    fileprivate(set) var visible = RemoteConfigDiff()
    fileprivate(set) var query = ""
    fileprivate(set) var failure: Failure?
    var googleAccessPrompt: GoogleAccessPrompt?

    init(_ first: RemoteConfigVersionInfo, _ second: RemoteConfigVersionInfo) {
        (older, newer) = first.isOlder(than: second) ? (first, second) : (second, first)
    }

    /// Changes with the pair compared.
    var pair: String { "\(older.number)-\(newer.number)" }

    var diff: RemoteConfigDiff? {
        if case .changes(let diff) = content { return diff }
        return nil
    }

    fileprivate mutating func updateVisible() {
        visible = diff?.filtered(.all, query: query) ?? RemoteConfigDiff()
    }
}

// MARK: - Implementation

/// The total difference between two versions, always from the older to the
/// newer.
@MainActor
final class RemoteConfigComparisonViewModel: RemoteConfigComparisonViewModelProtocol {

    @Published private(set) var uiState: RemoteConfigComparisonUiState
    let store: RemoteConfigHistoryStore

    init(_ first: RemoteConfigVersionInfo, _ second: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore) {
        self.store = store
        uiState = RemoteConfigComparisonUiState(first, second)
    }

    // MARK: - Load

    func load() async {
        guard uiState.content == nil, uiState.failure == nil else { return }
        uiState.googleAccessPrompt = store.promptBeforeLoading()
        guard uiState.googleAccessPrompt == nil else { return }
        let (older, newer) = (uiState.older, uiState.newer)
        async let olderResult = result(of: older)
        async let newerResult = result(of: newer)
        let results = await (olderResult, newerResult)
        guard isShowing(older, newer), !Task.isCancelled else { return }

        switch results {
        case (.success(let old), .success(let new)):
            let content = await Task.detached(priority: .userInitiated) { () -> RemoteConfigComparisonUiState.Content in
                let diff = RemoteConfigDiffer.diff(from: old, to: new)
                if !diff.isEmpty { return .changes(diff) }
                return diff.hasUnrecognizedChanges ? .unrecognized(.templates(from: old, to: new)) : .noChanges
            }.value
            guard isShowing(older, newer) else { return }
            uiState.content = content
            uiState.updateVisible()
        case (.failure(let error), .success):
            show(error) { .side(older, loaded: newer, $0) }
        case (.success, .failure(let error)):
            show(error) { .side(newer, loaded: older, $0) }
        case (.failure(let error), .failure):
            show(error) { .both($0) }
        }
    }

    private func result(of version: RemoteConfigVersionInfo) async -> Result<RemoteConfigSnapshot, Error> {
        do {
            return .success(try await store.snapshot(of: version))
        } catch {
            return .failure(error)
        }
    }

    private func isShowing(_ older: RemoteConfigVersionInfo, _ newer: RemoteConfigVersionInfo) -> Bool {
        uiState.older == older && uiState.newer == newer
    }

    private func show(_ error: Error, as failure: (RemoteConfigLoadFailure) -> RemoteConfigComparisonUiState.Failure) {
        switch store.problem(for: error) {
        case .access(let prompt): uiState.googleAccessPrompt = prompt
        case .failure(let reason): uiState.failure = failure(reason)
        }
    }

    func retry() async {
        uiState.failure = nil
        await load()
    }

    func replaceFailedSide(with version: RemoteConfigVersionInfo) {
        guard case .side(_, let loaded, _) = uiState.failure else { return }
        uiState = RemoteConfigComparisonUiState(loaded, version)
    }

    func setQuery(_ query: String) {
        guard query != uiState.query else { return }
        uiState.query = query
        uiState.updateVisible()
    }

    // MARK: - Google access

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt else { return }
        guard await store.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await load()
    }
}
