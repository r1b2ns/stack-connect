import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigVersionDetailViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigVersionDetailUiState { get set }
    var store: RemoteConfigHistoryStore { get }
    /// Reads the version and the one before it; nothing when already read.
    func load() async
    func retry() async
    /// Shows another version in place.
    func show(_ version: RemoteConfigVersionInfo)
    /// The version published after this one, when there is one.
    func showNewer()
    /// The version published before this one; may read the next page first.
    func showOlder() async
    func setFilter(_ filter: RemoteConfigChangeFilter)
    func setQuery(_ query: String)
    func resolveGoogleAccess() async
    /// Reads the version list again, after this version expired.
    func reloadList() async
}

// MARK: - UiState

struct RemoteConfigVersionDetailUiState {

    enum Content: Equatable {
        /// The project's first version: its content, not "42 added".
        case firstVersion(RemoteConfigContents)
        /// The version before is no longer kept.
        case noEarlierVersion
        /// Published with the content the version before already had.
        case noChanges(base: RemoteConfigVersionInfo)
        /// Only something the app doesn't know changed: the raw JSON's diff.
        case unrecognized(base: RemoteConfigVersionInfo, RemoteConfigValueRoute)
        case changes(base: RemoteConfigVersionInfo, RemoteConfigDiff)
    }

    fileprivate(set) var version: RemoteConfigVersionInfo
    var isLoading = false
    /// The next page is being read to find the version before.
    var isFindingOlder = false
    var toastMessage: ToastMessage?
    fileprivate(set) var content: Content?
    /// Nothing to show under the header and why.
    var failure: RemoteConfigLoadFailure?
    var googleAccessPrompt: GoogleAccessPrompt?
    fileprivate(set) var filter: RemoteConfigChangeFilter = .all
    fileprivate(set) var query = ""
    /// The chips worth offering, with how many changes each has.
    fileprivate(set) var filterCounts: [RemoteConfigChangeFilter: Int] = [:]
    /// The changes `filter` and `query` keep.
    fileprivate(set) var visible = RemoteConfigDiff()

    var filters: [RemoteConfigChangeFilter] { RemoteConfigChangeFilter.allCases.filter { filterCounts[$0] != nil } }

    /// The whole diff, when there is one.
    var diff: RemoteConfigDiff? {
        if case .changes(_, let diff) = content { return diff }
        return nil
    }

    fileprivate mutating func setContent(_ content: Content?) {
        self.content = content
        filter = .all
        filterCounts = diff.map { diff in
            Dictionary(uniqueKeysWithValues: diff.filters.map { ($0, diff.filtered($0).changeCount) })
        } ?? [:]
        updateVisible()
    }

    fileprivate mutating func updateVisible() {
        visible = diff?.filtered(filter, query: query) ?? RemoteConfigDiff()
    }
}

// MARK: - Implementation

/// What a version changed: always compared with the one published right
/// before it (a rollback too: that is what changed for users).
@MainActor
final class RemoteConfigVersionDetailViewModel: RemoteConfigVersionDetailViewModelProtocol {

    @Published var uiState: RemoteConfigVersionDetailUiState
    let store: RemoteConfigHistoryStore
    private let analytics: AnalyticsTracking

    init(version: RemoteConfigVersionInfo, store: RemoteConfigHistoryStore, analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.store = store
        self.analytics = analytics
        uiState = RemoteConfigVersionDetailUiState(version: version)
    }

    // MARK: - Load

    func load() async {
        guard uiState.content == nil, uiState.failure == nil else { return }
        let version = uiState.version
        uiState.googleAccessPrompt = store.promptBeforeLoading()
        guard uiState.googleAccessPrompt == nil else { return }
        uiState.isLoading = true
        do {
            let content = try await makeContent(of: version)
            // Another version was asked for meanwhile.
            guard version == uiState.version else { return }
            uiState.setContent(content)
        } catch {
            guard version == uiState.version, !Task.isCancelled, !(error is CancellationError) else { return }
            switch store.problem(for: error) {
            case .access(let prompt): uiState.googleAccessPrompt = prompt
            case .failure(let failure): uiState.failure = failure
            }
        }
        uiState.isLoading = false
    }

    func retry() async {
        uiState.failure = nil
        await load()
    }

    private func makeContent(of version: RemoteConfigVersionInfo) async throws -> RemoteConfigVersionDetailUiState.Content {
        if version.isFirst {
            let template = try await store.snapshot(of: version).template
            return .firstVersion(await Task.detached(priority: .userInitiated) { RemoteConfigContents(template: template) }.value)
        }
        guard let base = try await store.previous(of: version) else { return .noEarlierVersion }
        async let newer = store.snapshot(of: version)
        async let older = store.snapshot(of: base)
        let new = try await newer
        let old: RemoteConfigSnapshot
        do {
            old = try await older
        } catch RemoteConfigHistoryError.versionExpired {
            // Older ones expired before it: there is nothing to go back to.
            return .noEarlierVersion
        }
        return await Task.detached(priority: .userInitiated) {
            let diff = RemoteConfigDiffer.diff(from: old, to: new)
            if !diff.isEmpty { return .changes(base: base, diff) }
            guard diff.hasUnrecognizedChanges else { return .noChanges(base: base) }
            return .unrecognized(base: base, .templates(from: old, to: new))
        }.value
    }

    func show(_ version: RemoteConfigVersionInfo) {
        guard version != uiState.version else { return }
        uiState = RemoteConfigVersionDetailUiState(version: version)
    }

    func showNewer() {
        if let newer = store.next(of: uiState.version) { show(newer) }
    }

    func showOlder() async {
        guard !uiState.isFindingOlder else { return }
        let version = uiState.version
        uiState.isFindingOlder = true
        defer { uiState.isFindingOlder = false }
        do {
            let older = try await store.previous(of: version)
            guard version == uiState.version, let older else { return }
            show(older)
        } catch {
            _ = store.problem(for: error)
            uiState.toastMessage = ToastMessage(RemoteConfigHistoryCopy.pageFailed, icon: "exclamationmark.triangle.fill")
        }
    }

    func reloadList() async {
        do {
            try await store.reload()
        } catch {
            // The list stays as it was, without this version.
            _ = store.problem(for: error)
        }
    }

    // MARK: - Filter and search

    func setFilter(_ filter: RemoteConfigChangeFilter) {
        guard filter != uiState.filter else { return }
        uiState.filter = filter
        uiState.updateVisible()
        analytics.track(.buttonTap(.filter, on: .remoteConfigVersionDetail))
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

extension RemoteConfigValueRoute {
    /// The original JSON of two versions, line by line.
    static func templates(from old: RemoteConfigSnapshot, to new: RemoteConfigSnapshot) -> RemoteConfigValueRoute {
        RemoteConfigValueRoute(
            parameter: nil, title: RemoteConfigChangeCopy.templateJSON,
            versions: RemoteConfigHistoryCopy.span(from: old.info, to: new.info), isJSON: true,
            content: .change(from: old.rawJSON, to: new.rawJSON,
                             RemoteConfigTextChange.lines(from: old.rawJSON, to: new.rawJSON, isJSON: true))
        )
    }
}
