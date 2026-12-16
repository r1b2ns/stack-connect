import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeReleaseDetailViewModelProtocol: ObservableObject {
    var uiState: CodeReleaseDetailUiState { get }
    /// Pull to refresh: the release of the same tag again, tracked.
    func refresh() async
    /// "Read All" / "Show Less" of long notes.
    func toggleNotes()
}

// MARK: - UiState

struct CodeReleaseDetailUiState {
    /// Notes longer than this many Markdown blocks start collapsed.
    static let collapsedNoteBlocks = 6

    var release: CodeRelease
    let repository: CodeRepository
    let account: AccountModel
    var isNotesExpanded = false
    var isRefreshing = false
    /// Why the last refresh failed (the release shown stays).
    var error: String?

    init(release: CodeRelease, repository: CodeRepository, account: AccountModel) {
        self.release = release
        self.repository = repository
        self.account = account
    }

    /// The notes, `nil` when empty.
    var notes: String? {
        guard let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
        return body
    }

    /// The notes are long enough to collapse ("Read All").
    var canCollapseNotes: Bool {
        guard let notes else { return false }
        return StackMarkdownDocument(markdown: notes).blocks.count > Self.collapsedNoteBlocks
    }

    /// The blocks shown: all, unless long notes are collapsed.
    var visibleNoteBlocks: Int? {
        canCollapseNotes && !isNotesExpanded ? Self.collapsedNoteBlocks : nil
    }

    /// Binaries first, then the source archives the host generates.
    var assets: [CodeReleaseAsset] {
        release.assets.filter { !$0.isSourceArchive } + release.assets.filter(\.isSourceArchive)
    }

    /// "Published by mateus-r · 2 hours ago", what the host said of it.
    var publishedLine: String? {
        let by = release.author.flatMap { $0.isEmpty ? nil : CodeDiscoveryCopy.publishedBy($0) }
        let when = release.publishedAt?.formatted(.relative(presentation: .named).locale(.app))
        let parts = [by, when].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Implementation

/// One release (plan `code-repositories-and-feed.md`, Release board): its
/// notes (long ones collapsed), files with their size, the tag (its commits)
/// and the host page. Opened with the release the list already read; pull
/// to refresh reads it again by tag (`CodeReleaseReading.release(tag:in:)`).
@MainActor
final class CodeReleaseDetailViewModel: CodeReleaseDetailViewModelProtocol {

    @Published private(set) var uiState: CodeReleaseDetailUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking

    init(
        release: CodeRelease,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeReleaseDetailUiState(release: release, repository: repository, account: account)
    }

    func toggleNotes() {
        guard uiState.canCollapseNotes else { return }
        uiState.isNotesExpanded.toggle()
    }

    func refresh() async {
        await performRefresh()
        analytics.track(.action(.refresh, on: .codeReleaseDetail, result: uiState.error == nil ? .success : .failure))
    }

    private func performRefresh() async {
        let repository = uiState.repository
        guard let reader = providers.makeCapability((any CodeReleaseReading).self, for: uiState.account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            return
        }
        uiState.isRefreshing = true
        defer { uiState.isRefreshing = false }
        do {
            guard let release = try await reader.release(tag: uiState.release.tagName, in: repository) else {
                uiState.error = CodeHostError.notFound.message(host: repository.host)
                return
            }
            // The list marked the latest; a single read can't tell.
            var updated = release
            updated.isLatest = uiState.release.isLatest
            uiState.release = updated
            uiState.error = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeReleaseDetail] Release failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
        }
    }
}
