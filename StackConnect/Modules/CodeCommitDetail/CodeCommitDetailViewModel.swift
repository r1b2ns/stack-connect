import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeCommitDetailViewModelProtocol: ObservableObject {
    var uiState: CodeCommitDetailUiState { get }
    /// First appearance only: the commit and its checks.
    func load() async
    /// Pull to refresh (and Retry): both again, tracked.
    func refresh() async
    /// Copies the full SHA; the button shows "Copied" for a moment.
    func copySHA()
}

// MARK: - UiState

/// What the checks card shows: the commit's runs (the latest of each
/// workflow) or, when only the combined status is known, none.
struct CodeCommitChecks: Hashable {
    /// Sorted by name; empty when the host only answered a status.
    var runs: [CodePipelineRun]
    var status: CodePipelineStatus

    /// Where a tap goes: the run detail when there is exactly one run, the
    /// Runs list filtered to the commit when there are several, else (only a
    /// status is known) the commit on its host (`webURL`), which lists every
    /// check.
    func destination(webURL: URL?) -> CodeCommitChecksDestination? {
        if runs.count == 1, let run = runs.first { return .run(run) }
        if runs.count > 1 { return .runs }
        return webURL.map { .web($0) }
    }
}

extension CodeCommitChecks {

    /// "Build & Test: Running · UI Tests: Failed", or the status alone.
    var summary: String {
        guard !runs.isEmpty else { return status.title }
        return runs
            .map { "\($0.name ?? PipelineRunDetailCopy.untitled): \($0.status.title)" }
            .joined(separator: " · ")
    }
}

enum CodeCommitChecksDestination: Hashable {
    case run(CodePipelineRun)
    /// The Runs list scoped to the commit (and its branch).
    case runs
    case web(URL)
}

struct CodeCommitDetailUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// The branch the commit was reached from; `nil` when unknown.
    let branch: String?
    /// The row the commit was opened from: the header shows it until the
    /// detail arrives.
    let commit: CodeCommit
    var detail: CodeCommitDetail?
    /// `nil` while unknown (not looked up, no run, lookup failed): no card.
    var checks: CodeCommitChecks?
    var isLoading = false
    var hasLoaded = false
    var error: String?
    /// The SHA button shows "Copied".
    var isSHACopied = false

    init(repository: CodeRepository, account: AccountModel, branch: String?, commit: CodeCommit) {
        self.repository = repository
        self.account = account
        self.branch = branch
        self.commit = commit
    }

    var sha: String { commit.sha }
    var shortSHA: String { CodeCommitRow.shortSHA(sha) }
    var title: String { detail?.commit.title ?? commit.title }
    var message: String? { detail?.body }
    /// The login when the host linked one (GitHub), else the author's name.
    var author: String? { detail?.authorLogin ?? detail?.commit.author ?? commit.author }
    var date: Date? { detail?.commit.date ?? commit.date }
    var parentShortSHAs: [String] { (detail?.parentSHAs ?? []).map(CodeCommitRow.shortSHA) }
    var files: [CodeFileChange] { detail?.files ?? [] }
    /// Azure DevOps doesn't count lines: no +/− at all then.
    var showsLineCounts: Bool { detail.map { !$0.files.isEmpty && $0.hasLineCounts } ?? false }
    var webURL: URL? { CodeHostWebURL.sanitized(detail?.commit.webURL ?? commit.webURL) }
    var checksDestination: CodeCommitChecksDestination? { checks?.destination(webURL: webURL) }
}

// MARK: - Implementation

/// One commit (plan `code-navigation.md`, phase 3, CommitDetail board): its
/// full message, author, SHA (copied in full), branch and parents, a checks
/// card from the commit's CI runs (best effort, hidden when nothing is
/// known) and the changed files with their line counts. In memory only.
@MainActor
final class CodeCommitDetailViewModel: CodeCommitDetailViewModelProtocol {

    @Published private(set) var uiState: CodeCommitDetailUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let pasteboard: CodePasteboardWriting
    private let copiedDuration: Duration
    private var browser: (any CodeHostBrowsing)?
    /// Puts the SHA button back after `copiedDuration` (tests await it).
    private(set) var copiedResetTask: Task<Void, Never>?

    init(
        commit: CodeCommit,
        repository: CodeRepository,
        account: AccountModel,
        branch: String?,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        pasteboard: CodePasteboardWriting = SystemCodePasteboard(),
        copiedDuration: Duration = .seconds(1.5)
    ) {
        self.uiState = CodeCommitDetailUiState(repository: repository, account: account, branch: branch, commit: commit)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.pasteboard = pasteboard
        self.copiedDuration = copiedDuration
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeCommitDetail, result: uiState.error == nil ? .success : .failure))
    }

    func copySHA() {
        pasteboard.copy(uiState.sha)
        uiState.isSHACopied = true
        analytics.track(.buttonTap(.copySha, on: .codeCommitDetail))
        copiedResetTask?.cancel()
        let duration = copiedDuration
        copiedResetTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.uiState.isSHACopied = false
        }
    }

    // MARK: - Loading

    private func performLoad() async {
        guard let browser = makeBrowser() else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        let sha = uiState.sha
        let branch = uiState.branch
        let repository = uiState.repository
        async let checks = Self.checks(of: sha, branch: branch, repository: repository, browser: browser)
        await loadDetail(browser: browser)
        uiState.checks = await checks
    }

    private func loadDetail(browser: any CodeHostBrowsing) async {
        let repository = uiState.repository
        do {
            uiState.detail = try await browser.commitDetail(sha: uiState.sha, in: repository)
            uiState.error = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeCommitDetail] Commit failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
        }
    }

    /// The commit's checks, best effort: the latest run of each workflow
    /// among the first page of the commit's runs (`CodeRunFilter.commitSHA`,
    /// on `branch` when known); without a run there, the commit's combined
    /// status alone (looked up per commit); `nil` when neither answers.
    nonisolated static func checks(of sha: String, branch: String?, repository: CodeRepository,
                                   browser: any CodeHostBrowsing) async -> CodeCommitChecks? {
        if let page = try? await browser.pipelineRuns(in: repository, filter: CodeRunFilter(branch: branch, commitSHA: sha), cursor: nil) {
            let runs = latestRuns(of: sha, in: page.items)
            if let status = CodePipelineStatus.combined(runs.map(\.status)) {
                return CodeCommitChecks(runs: runs, status: status)
            }
        }
        guard let statuses = try? await browser.commitStatuses(for: [sha], branch: nil, in: repository),
              let status = statuses[sha] else {
            Log.print.notice("[CodeCommitDetail] No CI known for the commit")
            return nil
        }
        return CodeCommitChecks(runs: [], status: status)
    }

    /// The runs of `sha` among `runs`, the latest of each workflow, by name.
    nonisolated static func latestRuns(of sha: String, in runs: [CodePipelineRun]) -> [CodePipelineRun] {
        let wanted = sha.lowercased()
        var latest: [String: CodePipelineRun] = [:]
        for run in runs where run.commitSHA?.lowercased() == wanted {
            let workflow = run.workflowId ?? run.name ?? run.id
            if let current = latest[workflow], (current.startedAt ?? .distantPast) >= (run.startedAt ?? .distantPast) {
                continue
            }
            latest[workflow] = run
        }
        return latest.values.sorted {
            ($0.name ?? "").localizedStandardCompare($1.name ?? "") == .orderedAscending
        }
    }

    private func makeBrowser() -> (any CodeHostBrowsing)? {
        if let browser { return browser }
        browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        return browser
    }
}
