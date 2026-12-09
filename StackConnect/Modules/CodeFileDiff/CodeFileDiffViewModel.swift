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
    /// A pull request's next page of files arrived: the same file stays
    /// shown (a commit's files never change).
    func setFiles(_ files: [CodeFileChange])
    /// Shows the file at `path` when it's one of the files (a pending
    /// comment tapped in the review sheet); `false` when it isn't.
    @discardableResult
    func showFile(path: String) -> Bool
}

// MARK: - Subject

/// What the diff viewer compares: a commit's files (code navigation) or a
/// pull request's (pull request reviews, phase 3). The rows, toggles and
/// previous / next behave the same for both; only where a file's diff is
/// read from differs.
enum CodeFileDiffSubject: Sendable {
    case commit(CodeCommitDetail)
    case pullRequest(CodePullRequestDetail)
}

// MARK: - UiState

struct CodeFileDiffUiState {
    let repository: CodeRepository
    let account: AccountModel
    let subject: CodeFileDiffSubject
    /// The files cycled through: the commit's, or the pull request's read
    /// so far.
    private(set) var files: [CodeFileChange]
    /// The shown file, in `files`.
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
        self.init(repository: repository, account: account, subject: .commit(commit), files: commit.files, path: path)
    }

    init(repository: CodeRepository, account: AccountModel, subject: CodeFileDiffSubject, files: [CodeFileChange], path: String) {
        self.repository = repository
        self.account = account
        self.subject = subject
        self.files = files
        self.index = files.firstIndex { $0.path == path } ?? 0
    }

    /// The commit, for a commit's diff.
    var commit: CodeCommitDetail? {
        guard case .commit(let commit) = subject else { return nil }
        return commit
    }

    /// The pull request, for a pull request's diff.
    var pullRequest: CodePullRequestDetail? {
        guard case .pullRequest(let detail) = subject else { return nil }
        return detail
    }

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

    var webURL: URL? {
        switch subject {
        case .commit(let commit):      return CodeHostWebURL.sanitized(commit.commit.webURL)
        case .pullRequest(let detail): return CodeHostWebURL.sanitized(detail.webURL)
        }
    }

    /// The error report's screen when no file is shown: the short SHA, or
    /// "#48".
    var subjectName: String {
        switch subject {
        case .commit(let commit):      return CodeCommitRow.shortSHA(commit.sha)
        case .pullRequest(let detail): return repository.host.pullRequestReference(detail.number)
        }
    }

    /// Replaces the files, keeping the shown one.
    mutating func replaceFiles(_ newFiles: [CodeFileChange]) {
        let path = file?.path
        files = newFiles
        index = path.flatMap { path in newFiles.firstIndex { $0.path == path } } ?? min(index, max(0, newFiles.count - 1))
    }
}

// MARK: - Implementation

/// One file's diff (plan `code-navigation.md`, phase 3, Diff board), with
/// previous / next cycling through the files without popping and the "Wrap
/// Lines" / "Only Changes" toggles (kept from file to file). Each diff is
/// read and turned into rows once, off the main actor, and kept for the
/// screen's life. In memory only.
///
/// The subject is a commit (`CodeHostBrowsing.fileDiff(of:in:repository:)`)
/// or, for pull request reviews, a pull request
/// (`CodePullRequestReading.fileDiff(of:in:repository:)`); its buttons are
/// tracked on `screen` (`code_file_diff` / `code_pull_request_file_diff`).
@MainActor
final class CodeFileDiffViewModel: CodeFileDiffViewModelProtocol {

    @Published private(set) var uiState: CodeFileDiffUiState

    let screen: AnalyticsScreen
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var browser: (any CodeHostBrowsing)?
    private var reader: (any CodePullRequestReading)?

    /// A commit's diff.
    convenience init(
        commit: CodeCommitDetail,
        path: String,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.init(uiState: CodeFileDiffUiState(repository: repository, account: account, commit: commit, path: path),
                  screen: .codeFileDiff, keychain: keychain, analytics: analytics, providers: providers)
    }

    /// A pull request's diff: `files` are the ones read so far
    /// (`setFiles(_:)` adds the next pages).
    convenience init(
        pullRequest: CodePullRequestDetail,
        files: [CodeFileChange],
        path: String,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.init(uiState: CodeFileDiffUiState(repository: repository, account: account, subject: .pullRequest(pullRequest),
                                               files: files, path: path),
                  screen: .codePullRequestFileDiff, keychain: keychain, analytics: analytics, providers: providers)
    }

    private init(uiState: CodeFileDiffUiState, screen: AnalyticsScreen, keychain: KeyStorable, analytics: AnalyticsTracking,
                 providers: (any CodeHostProviderMaking)?) {
        self.uiState = uiState
        self.screen = screen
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
        analytics.track(.buttonTap(.nextFile, on: screen))
    }

    func showPreviousFile() {
        guard uiState.canSwitchFiles else { return }
        uiState.index = (uiState.index - 1 + uiState.files.count) % uiState.files.count
        analytics.track(.buttonTap(.previousFile, on: screen))
    }

    @discardableResult
    func showFile(path: String) -> Bool {
        guard let index = uiState.files.firstIndex(where: { $0.path == path }) else { return false }
        uiState.index = index
        return true
    }

    func setWrapsLines(_ wraps: Bool) {
        guard wraps != uiState.wrapsLines else { return }
        uiState.wrapsLines = wraps
        analytics.track(.buttonTap(.wrapLines, on: screen, parameters: [AnalyticsParameterKey.enabled: .bool(wraps)]))
    }

    func setShowsOnlyChanges(_ onlyChanges: Bool) {
        guard onlyChanges != uiState.showsOnlyChanges else { return }
        uiState.showsOnlyChanges = onlyChanges
        analytics.track(.buttonTap(.onlyChanges, on: screen, parameters: [AnalyticsParameterKey.enabled: .bool(onlyChanges)]))
    }

    func setFiles(_ files: [CodeFileChange]) {
        guard uiState.pullRequest != nil, !files.isEmpty, files != uiState.files else { return }
        uiState.replaceFiles(files)
    }

    // MARK: - Loading

    private func read(_ file: CodeFileChange) async {
        let repository = uiState.repository
        uiState.loadingPaths.insert(file.path)
        defer { uiState.loadingPaths.remove(file.path) }
        do {
            let diff: CodeDiff
            switch uiState.subject {
            case .commit(let commit):
                guard let browser = makeBrowser() else {
                    uiState.errors[file.path] = CodeBrowsingCopy.noCredentials
                    return
                }
                diff = try await browser.fileDiff(of: file, in: commit, repository: repository)
            case .pullRequest(let detail):
                guard let reader = makeReader() else {
                    uiState.errors[file.path] = CodeBrowsingCopy.noCredentials
                    return
                }
                diff = try await reader.fileDiff(of: file, in: detail, repository: repository)
            }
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

    private func makeReader() -> (any CodePullRequestReading)? {
        if let reader { return reader }
        reader = providers.makePullRequestReader(for: uiState.account, keychain: keychain)
        return reader
    }
}
