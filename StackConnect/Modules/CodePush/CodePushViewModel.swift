import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodePushViewModelProtocol: ObservableObject {
    var uiState: CodePushUiState { get }
    /// First appearance only: the push's commits, then the head commit's
    /// CI and each commit's status side by side.
    func load() async
    /// Pull to refresh (and Retry), tracked.
    func refresh() async
}

// MARK: - UiState

struct CodePushUiState {
    let reference: CodePushReference
    let repository: CodeRepository
    let account: AccountModel
    var detail: CodePushDetail?
    /// The head commit's CI; `nil` while unknown or when there is none.
    var checks: CodeCommitChecks?
    var hasLoadedChecks = false
    /// Each commit's combined status, by SHA.
    var statuses: [String: CodePipelineStatus] = [:]
    var hasLoadedStatuses = false
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(reference: CodePushReference, repository: CodeRepository, account: AccountModel) {
        self.reference = reference
        self.repository = repository
        self.account = account
    }

    var commits: [CodeCommit] { detail?.commits ?? [] }

    /// What the host said was pushed (may exceed the commits listed).
    var commitCount: Int? { detail?.totalCommits ?? reference.commitCount }

    /// "**r1b2ns** pushed 3 commits to **master**".
    var headline: AttributedString {
        let actor = (detail?.reference.actor ?? reference.actor).flatMap { $0.isEmpty ? nil : $0 } ?? CodeFeedCopy.someone
        return CodeFeedCopy.pushed(actor: actor, count: commitCount, branch: reference.branch)
    }

    /// "8db10b9…8992e31"; the head alone for a new branch.
    var range: String? {
        let resolved = detail?.reference ?? reference
        let head = (resolved.headSHA ?? detail?.headCommit?.sha).map { String($0.prefix(7)) }
        guard let head else { return nil }
        guard let before = resolved.beforeSHA, !before.allSatisfy({ $0 == "0" }), !before.isEmpty else { return head }
        return "\(before.prefix(7))…\(head)"
    }

    /// "4 hours ago · 8db10b9…8992e31".
    var subtitle: String {
        let when = (reference.date ?? detail?.headCommit?.date).map { $0.formatted(.relative(presentation: .named).locale(.app)) }
        return [when, range].compactMap { $0 }.joined(separator: " · ")
    }

    var compareURL: URL? { CodeHostWebURL.sanitized(detail?.compareURL) }

    func ci(of commit: CodeCommit) -> CodeCommitCIState {
        guard hasLoadedStatuses else { return .unknown }
        return statuses[commit.sha].map(CodeCommitCIState.status) ?? .none
    }

    /// Where the CI card's button goes: one run's detail, the head commit's
    /// runs, else the commit on its host.
    var checksDestination: CodeCommitChecksDestination? {
        checks?.destination(webURL: CodeHostWebURL.sanitized(detail?.headCommit?.webURL))
    }

    /// The Runs list of the head commit (several runs).
    var runsScope: CodeRunsScope {
        CodeRunsScope(branch: reference.branch, commitSHA: detail?.headCommit?.sha)
    }
}

// MARK: - Implementation

/// The commits of one push (plan `code-repositories-and-feed.md`, phase 6,
/// Push board), opened from the Feed: who pushed how many commits to which
/// branch, the newest commit's CI ("View Run"), the commits with their CI
/// mark (a tap opens the commit detail), Compare on the host.
@MainActor
final class CodePushViewModel: CodePushViewModelProtocol {

    @Published private(set) var uiState: CodePushUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking

    init(
        reference: CodePushReference,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.uiState = CodePushUiState(reference: reference, repository: repository, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codePush, result: uiState.error == nil ? .success : .failure))
    }

    private func performLoad() async {
        let account = uiState.account
        guard let reader = providers.makeCapability((any CodePushReading).self, for: account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        let repository = uiState.repository
        let detail: CodePushDetail
        do {
            detail = try await reader.pushDetail(uiState.reference, in: repository)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodePush] Push failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
            return
        }
        uiState.detail = detail
        uiState.error = nil
        guard let browser = providers.makeBrowser(for: account, keychain: keychain) else {
            uiState.hasLoadedChecks = true
            return
        }
        let branch = uiState.reference.branch
        let shas = detail.commits.map(\.sha)
        async let checks = Self.checks(of: detail.headCommit?.sha, branch: branch, repository: repository, browser: browser)
        async let statuses = try? browser.commitStatuses(for: shas, branch: branch, in: repository)
        uiState.checks = await checks
        uiState.hasLoadedChecks = true
        uiState.statuses = await statuses ?? [:]
        uiState.hasLoadedStatuses = true
    }

    /// The head commit's CI (`nil` without a head or a run).
    nonisolated private static func checks(of sha: String?, branch: String, repository: CodeRepository,
                                           browser: any CodeHostBrowsing) async -> CodeCommitChecks? {
        guard let sha else { return nil }
        return await CodeCommitDetailViewModel.checks(of: sha, branch: branch, repository: repository, browser: browser)
    }
}
