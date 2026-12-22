import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigHistoryViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigHistoryUiState { get }
    var store: RemoteConfigHistoryStore { get }
    /// Reads the list the first time; coming back from a version reads
    /// nothing.
    func loadIfNeeded() async
    /// Retry after a failure, or the list again after a version expired.
    func reload() async
    /// Pull to refresh.
    func refresh() async
    /// Reads the next page as the end of the list shows.
    func loadMoreIfNeeded(after version: RemoteConfigVersionInfo) async
    /// Retry of a page that failed.
    func loadMore() async
    func resolveGoogleAccess() async
}

// MARK: - UiState

struct RemoteConfigHistoryUiState {

    /// The versions of one day, newest first.
    struct Day: Identifiable, Equatable {
        /// `nil`: Firebase has no date for them.
        let day: Date?
        var versions: [RemoteConfigVersionInfo]

        var id: String { versions.first?.number ?? "" }
    }

    let project: FirebaseProjectModel
    let account: AccountModel
    fileprivate(set) var versions: [RemoteConfigVersionInfo] = []
    fileprivate(set) var days: [Day] = []
    var isLoading = false
    var hasLoaded = false
    var hasMore = false
    var isLoadingMore = false
    /// The next page couldn't be read; what was loaded stays.
    var pageFailed = false
    /// Nothing to show and why.
    var failure: RemoteConfigLoadFailure?
    var googleAccessPrompt: GoogleAccessPrompt?

    var neverPublished: Bool { hasLoaded && versions.isEmpty && !hasMore }
    /// Only the active version is kept: nothing to compare it with.
    var hasOnlyOneVersion: Bool { hasLoaded && versions.count == 1 && !hasMore }

    mutating func setVersions(_ versions: [RemoteConfigVersionInfo], calendar: Calendar = .current) {
        self.versions = versions
        days = versions.reduce(into: []) { days, version in
            let day = version.date.map(calendar.startOfDay)
            if days.last?.day == day, !days.isEmpty {
                days[days.count - 1].versions.append(version)
            } else {
                days.append(Day(day: day, versions: [version]))
            }
        }
    }
}

// MARK: - Implementation

@MainActor
final class RemoteConfigHistoryViewModel: RemoteConfigHistoryViewModelProtocol {

    @Published private(set) var uiState: RemoteConfigHistoryUiState
    let store: RemoteConfigHistoryStore

    private let analytics: AnalyticsTracking
    private var subscriptions: Set<AnyCancellable> = []

    /// How close to the end of the list the next page starts loading.
    private static let loadMoreThreshold = 5

    init(store: RemoteConfigHistoryStore, analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.store = store
        self.analytics = analytics
        uiState = RemoteConfigHistoryUiState(project: store.project, account: store.account)
        // A page read, or a version found expired, by another screen.
        store.$versions.sink { [weak self] in self?.uiState.setVersions($0) }.store(in: &subscriptions)
        store.$hasMore.sink { [weak self] in self?.uiState.hasMore = $0 }.store(in: &subscriptions)
    }

    // MARK: - Load

    func loadIfNeeded() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await reload()
    }

    func refresh() async {
        await reload()
        let failed = uiState.failure != nil || uiState.googleAccessPrompt != nil
        analytics.track(.action(.refresh, on: .remoteConfigVersions, result: failed ? .failure : .success))
    }

    func reload() async {
        uiState.googleAccessPrompt = store.promptBeforeLoading()
        guard uiState.googleAccessPrompt == nil else { return }
        uiState.isLoading = true
        uiState.failure = nil
        do {
            try await store.reload()
            uiState.hasLoaded = true
            uiState.pageFailed = false
        } catch {
            show(error)
        }
        uiState.isLoading = false
    }

    private func show(_ error: Error) {
        // Leaving the screen or pulling again is not a failure.
        guard !(error is CancellationError) else { return }
        switch store.problem(for: error) {
        case .access(let prompt): uiState.googleAccessPrompt = prompt
        case .failure(let failure): uiState.failure = failure
        }
    }

    func loadMoreIfNeeded(after version: RemoteConfigVersionInfo) async {
        guard uiState.hasMore, !uiState.pageFailed,
              uiState.versions.suffix(Self.loadMoreThreshold).contains(version) else { return }
        await loadMore()
    }

    func loadMore() async {
        guard !uiState.isLoadingMore, store.hasMore else { return }
        uiState.isLoadingMore = true
        uiState.pageFailed = false
        do {
            try await store.loadMore()
        } catch {
            uiState.pageFailed = true
            _ = store.problem(for: error)
        }
        uiState.isLoadingMore = false
    }

    // MARK: - Google access

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt else { return }
        guard await store.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await reload()
    }
}
