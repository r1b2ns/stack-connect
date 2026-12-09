import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeFileDiffViewModelProtocol: ObservableObject {
    var uiState: CodeFileDiffUiState { get }
    /// The shown file's diff, unless it was read already.
    func load() async
    /// Retry after a failure: the shown file's diff again.
    func retry() async
    /// The next file, the first one after the last.
    func showNextFile()
    /// The previous file, the last one before the first.
    func showPreviousFile()
    func setWrapsLines(_ wraps: Bool)
    func setShowsOnlyChanges(_ onlyChanges: Bool)
}

// MARK: - UiState

struct CodeFileDiffUiState {
    let repository: CodeRepository
    let account: AccountModel
    let commit: CodeCommitDetail
    /// The shown file, in `commit.files`.
    var index: Int
    var wrapsLines = false
    var showsOnlyChanges = false
    /// Every file read so far, by path: going back and forth never reads a
    /// file twice.
    var contents: [String: CodeFileDiffContent] = [:]
    /// Why a file couldn't be read, by path.
    var errors: [String: String] = [:]
    var loadingPaths: Set<String> = []

    init(repository: CodeRepository, account: AccountModel, commit: CodeCommitDetail, path: String) {
        self.repository = repository
        self.account = account
        self.commit = commit
        self.index = commit.files.firstIndex { $0.path == path } ?? 0
    }

    var files: [CodeFileChange] { commit.files }
    /// `nil` only for a commit without files (never pushed).
    var file: CodeFileChange? { files.indices.contains(index) ? files[index] : nil }
    /// "2 of 4": 1-based.
    var position: Int { index + 1 }
    var canSwitchFiles: Bool { files.count > 1 }

    var content: CodeFileDiffContent? { file.flatMap { contents[$0.path] } }
    var error: String? { file.flatMap { errors[$0.path] } }
    var isLoading: Bool { content == nil && error == nil && (file.map { loadingPaths.contains($0.path) } ?? false) }

    /// The rows to draw: every row, or only hunk headers and changed lines.
    var rows: [CodeDiffRow] {
        guard case .lines(let rows) = content else { return [] }
        return showsOnlyChanges ? rows.changes : rows.all
    }

    var lineRows: CodeDiffRows? {
        guard case .lines(let rows) = content else { return nil }
        return rows
    }

    /// The diff's own counts once read (Azure DevOps has no others), else
    /// the host's.
    var additions: Int? { lineRows?.additions ?? file?.additions }
    var deletions: Int? { lineRows?.deletions ?? file?.deletions }

    var webURL: URL? { CodeHostWebURL.sanitized(commit.commit.webURL) }
}

// MARK: - Implementation

/// One file's diff (plan `code-navigation.md`, phase 3, Diff board), with
/// previous / next cycling through the commit's files without popping and
/// the "Wrap Lines" / "Only Changes" toggles (kept from file to file). Each
/// diff is read and turned into rows once, off the main actor, and kept for
/// the screen's life. In memory only.
@MainActor
final class CodeFileDiffViewModel: CodeFileDiffViewModelProtocol {

    @Published private(set) var uiState: CodeFileDiffUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var browser: (any CodeHostBrowsing)?

    init(
        commit: CodeCommitDetail,
        path: String,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.uiState = CodeFileDiffUiState(repository: repository, account: account, commit: commit, path: path)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
    }

    func load() async {
        guard let file = uiState.file, uiState.contents[file.path] == nil, uiState.errors[file.path] == nil,
              !uiState.loadingPaths.contains(file.path) else { return }
        await read(file)
    }

    func retry() async {
        guard let file = uiState.file else { return }
        uiState.errors[file.path] = nil
        await load()
    }

    func showNextFile() {
        guard uiState.canSwitchFiles else { return }
        uiState.index = (uiState.index + 1) % uiState.files.count
        analytics.track(.buttonTap(.nextFile, on: .codeFileDiff))
    }

    func showPreviousFile() {
        guard uiState.canSwitchFiles else { return }
        uiState.index = (uiState.index - 1 + uiState.files.count) % uiState.files.count
        analytics.track(.buttonTap(.previousFile, on: .codeFileDiff))
    }

    func setWrapsLines(_ wraps: Bool) {
        guard wraps != uiState.wrapsLines else { return }
        uiState.wrapsLines = wraps
        analytics.track(.buttonTap(.wrapLines, on: .codeFileDiff, parameters: [AnalyticsParameterKey.enabled: .bool(wraps)]))
    }

    func setShowsOnlyChanges(_ onlyChanges: Bool) {
        guard onlyChanges != uiState.showsOnlyChanges else { return }
        uiState.showsOnlyChanges = onlyChanges
        analytics.track(.buttonTap(.onlyChanges, on: .codeFileDiff, parameters: [AnalyticsParameterKey.enabled: .bool(onlyChanges)]))
    }

    // MARK: - Loading

    private func read(_ file: CodeFileChange) async {
        let repository = uiState.repository
        guard let browser = makeBrowser() else {
            uiState.errors[file.path] = CodeBrowsingCopy.noCredentials
            return
        }
        let commit = uiState.commit
        uiState.loadingPaths.insert(file.path)
        defer { uiState.loadingPaths.remove(file.path) }
        do {
            let diff = try await browser.fileDiff(of: file, in: commit, repository: repository)
            uiState.contents[file.path] = await Self.content(of: diff)
        } catch {
            // Moving to another file cancels the read: nothing to report,
            // the file is read again when shown again.
            if error is CancellationError || Task.isCancelled { return }
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeFileDiff] Diff failed: \(codeHostError.category, privacy: .public)")
            uiState.errors[file.path] = codeHostError.message(host: repository.host)
        }
    }

    /// The rows, built off the main actor (a diff can be thousands of lines).
    nonisolated private static func content(of diff: CodeDiff) async -> CodeFileDiffContent {
        CodeFileDiffContent(diff)
    }

    private func makeBrowser() -> (any CodeHostBrowsing)? {
        if let browser { return browser }
        browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        return browser
    }
}
