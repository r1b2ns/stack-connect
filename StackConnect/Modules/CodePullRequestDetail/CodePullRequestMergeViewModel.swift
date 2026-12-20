import Foundation
import StackProtocols

// MARK: - Protocol

/// The merge sheet of one pull request (Merge board): readiness, method,
/// commit title / message, "Delete branch", Merge.
@MainActor
protocol CodePullRequestMergeViewModelProtocol: ObservableObject {
    var uiState: CodePullRequestMergeUiState { get }
    /// The detail's Merge (tracked): the sheet; the token's write access is
    /// probed when unknown.
    func present() async
    /// Cancel, a swipe down, Done (not while merging).
    func dismiss()
    /// A method picked (tracked): untouched fields take its defaults.
    func selectMethod(_ method: CodeMergeMethod)
    func setTitle(_ title: String)
    func setMessage(_ message: String)
    /// "Delete branch" switched (tracked).
    func setDeleteSourceBranch(_ delete: Bool)
    /// "Merge without waiting for requirements to be met" switched (only
    /// where offered).
    func setBypassRules(_ bypass: Bool)
    /// Azure DevOps: the reason to bypass the policies.
    func setBypassReason(_ reason: String)
    /// Merge (tracked). With the bypass on, asks for a confirmation first
    /// (`sheet.isConfirmingBypass`). A failure keeps the sheet and its
    /// fields.
    func merge() async
    /// The bypass confirmation's Merge: merges bypassing the rules.
    func confirmBypassMerge() async
    /// The bypass confirmation closed without merging.
    func cancelBypassConfirmation()
    /// The alert's Reload (the head moved): the pull request read again.
    func reloadAfterHeadChange() async
    func dismissError()
    /// The read-only sheet's "Update Token" or "Not Now".
    func closeReadOnlySheet(updateToken: Bool)
    func readOnlySheetDidDismiss()
    /// The reconnect wizard closed: write access is probed again.
    func tokenUpdateDidFinish() async
}

// MARK: - Events

extension Notification.Name {
    /// A pull request was merged from the app: open lists drop it
    /// (`CodePullRequestMergedEvent` in `object`).
    static let codePullRequestMerged = Notification.Name("CodePullRequestMerged")
}

/// What `codePullRequestMerged` carries.
struct CodePullRequestMergedEvent: Equatable, Sendable {
    let accountId: String
    let repositoryId: String
    let number: Int

    /// `notification`'s event, if it's one.
    init?(_ notification: Notification) {
        guard let event = notification.object as? CodePullRequestMergedEvent else { return nil }
        self = event
    }

    init(accountId: String, repositoryId: String, number: Int) {
        self.accountId = accountId
        self.repositoryId = repositoryId
        self.number = number
    }
}

// MARK: - Implementation

/// Pull request reviews, phase 5 (plan `pull-request-reviews.md`, Merge
/// board). Owned by the pull request detail
/// (`CodePullRequestDetailViewModel.merge`), which keeps its detail, checks
/// and reviewers current. Merge is disabled with the reason while the host
/// reports a block; an unknown mergeability lets the call decide and shows
/// the host's answer. The merge goes through `CodePullRequestWriting.merge`
/// with the head the user saw (a newer push is refused and offers Reload),
/// behind the token's write permission (`CodeHostWriteAccessCache.pullRequests`;
/// a 403 marks the account read-only and opens "This token only reads").
/// Once merged, the detail reads the pull request again (Merged) and open
/// lists drop it (`codePullRequestMerged`).
@MainActor
final class CodePullRequestMergeViewModel: CodePullRequestMergeViewModelProtocol {

    @Published private(set) var uiState: CodePullRequestMergeUiState

    /// The pull request read again (after a merge, or a moved head).
    var onReloadPullRequest: (@MainActor () async -> Void)?
    /// The read after a merge (tests await it).
    private(set) var mergeRefresh: Task<Void, Never>?

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let accessCache: CodeHostWriteAccessCache
    private let bypassSupport: CodeMergeBypassSupport
    private let notificationCenter: NotificationCenter
    private var writer: (any CodePullRequestWriting)?

    private static let screen = AnalyticsScreen.codePullRequestMerge

    init(
        detail: CodePullRequestDetail,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil,
        bypassSupport: CodeMergeBypassSupport? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.uiState = CodePullRequestMergeUiState(repository: repository, account: account, detail: detail)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.accessCache = accessCache ?? .pullRequests
        self.bypassSupport = bypassSupport ?? .shared
        self.notificationCenter = notificationCenter
        uiState.isBypassUnsupported = self.bypassSupport.isUnsupported(accountId: account.id)
    }

    // MARK: - Detail updates

    /// The detail was read again: its blocks, head and methods. A method no
    /// longer allowed falls back to the preferred one.
    func update(detail: CodePullRequestDetail) {
        uiState.detail = detail
        if !uiState.methods.contains(uiState.sheet.method), let method = detail.preferredMergeMethod {
            applyMethod(method)
        }
        if !uiState.offersBypass {
            uiState.sheet.bypassRules = false
            uiState.sheet.isConfirmingBypass = false
        }
    }

    /// The detail's checks and reviewers (readiness lines). `hasNoChecks`:
    /// the host answered that the pull request has no check.
    func update(checks: CodeCommitChecks?, hasNoChecks: Bool, reviewers: [CodePullRequestReviewer]?) {
        uiState.checks = checks
        uiState.hasNoChecks = hasNoChecks
        uiState.reviewers = reviewers
    }

    // MARK: - Sheet

    func present() async {
        guard uiState.canShowMerge, !uiState.sheet.isPresented else { return }
        analytics.track(.buttonTap(.merge, on: .codePullRequestDetail))
        // The bypass is never remembered: off each time the sheet opens.
        uiState.sheet.bypassRules = false
        uiState.sheet.isConfirmingBypass = false
        uiState.sheet.isPresented = true
        await loadWriteAccess()
    }

    func dismiss() {
        guard uiState.sheet.isPresented, !uiState.sheet.isMerging else { return }
        uiState.sheet.isPresented = false
        uiState.sheet.errorMessage = nil
        uiState.sheet.offersReload = false
    }

    func selectMethod(_ method: CodeMergeMethod) {
        guard method != uiState.sheet.method, uiState.methods.contains(method), !uiState.sheet.isMerging,
              uiState.sheet.result == nil else { return }
        applyMethod(method)
        analytics.track(.buttonTap(.mergeMethod, on: Self.screen,
                                   parameters: [AnalyticsParameterKey.method: .string(method.analyticsValue)]))
    }

    /// `method` with its default title and message where they weren't
    /// edited.
    private func applyMethod(_ method: CodeMergeMethod) {
        let detail = uiState.detail
        let repository = uiState.repository
        uiState.sheet.method = method
        if !uiState.sheet.isTitleEdited {
            uiState.sheet.title = CodeMergeDefaults.title(for: method, detail: detail, repository: repository) ?? ""
        }
        if !uiState.sheet.isMessageEdited {
            uiState.sheet.message = CodeMergeDefaults.message(for: method, detail: detail, repository: repository) ?? ""
        }
    }

    func setTitle(_ title: String) {
        guard title != uiState.sheet.title, !uiState.sheet.isMerging else { return }
        uiState.sheet.title = title
        uiState.sheet.isTitleEdited = true
    }

    func setMessage(_ message: String) {
        guard message != uiState.sheet.message, !uiState.sheet.isMerging else { return }
        uiState.sheet.message = message
        uiState.sheet.isMessageEdited = true
    }

    func setDeleteSourceBranch(_ delete: Bool) {
        guard delete != uiState.sheet.deleteSourceBranch, !uiState.isDeletionHostManaged, !uiState.sheet.isMerging else { return }
        uiState.sheet.deleteSourceBranch = delete
        analytics.track(.buttonTap(.deleteBranch, on: Self.screen, parameters: [AnalyticsParameterKey.enabled: .bool(delete)]))
    }

    func setBypassRules(_ bypass: Bool) {
        guard bypass != uiState.sheet.bypassRules, uiState.offersBypass || !bypass, !uiState.sheet.isMerging,
              uiState.sheet.result == nil else { return }
        uiState.sheet.bypassRules = bypass
    }

    func setBypassReason(_ reason: String) {
        guard reason != uiState.sheet.bypassReason, !uiState.sheet.isMerging else { return }
        uiState.sheet.bypassReason = reason
    }

    // MARK: - Merge

    func merge() async {
        guard uiState.sheet.isPresented, uiState.canMerge else { return }
        if uiState.isBypassing {
            uiState.sheet.isConfirmingBypass = true
            return
        }
        await performMerge()
    }

    /// Doesn't read `isConfirmingBypass`: the dialog may clear it (through
    /// `cancelBypassConfirmation`) before its button's action runs.
    func confirmBypassMerge() async {
        uiState.sheet.isConfirmingBypass = false
        guard uiState.sheet.isPresented, uiState.isBypassing, uiState.canMerge else { return }
        await performMerge()
    }

    func cancelBypassConfirmation() {
        uiState.sheet.isConfirmingBypass = false
    }

    private func performMerge() async {
        let options = uiState.options
        let methodValue = AnalyticsValue.string(options.method.analyticsValue)
        let bypassValue = AnalyticsValue.bool(options.bypassRules)
        analytics.track(.buttonTap(.confirmMerge, on: Self.screen, parameters: [AnalyticsParameterKey.method: methodValue,
                                                                                 AnalyticsParameterKey.bypass: bypassValue]))
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(uiState.host.providerType.rawValue)]
        parameters[AnalyticsParameterKey.method] = methodValue
        parameters[AnalyticsParameterKey.bypass] = bypassValue
        if isKnownReadOnly {
            Log.print.info("[CodeMerge] Read-only token: sheet before the merge")
            track(failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            uiState.isKnownReadOnly = true
            uiState.sheet.tokenFlow.showSheet()
            return
        }
        guard let writer = makeWriter() else {
            track(failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            uiState.sheet.errorMessage = CodeBrowsingCopy.noCredentials
            return
        }
        uiState.sheet.isMerging = true
        uiState.sheet.errorMessage = nil
        uiState.sheet.offersReload = false
        let detail = uiState.detail
        let repository = uiState.repository
        do {
            try await writer.merge(detail, options: options, in: repository)
        } catch {
            uiState.sheet.isMerging = false
            handleFailure(error, parameters: parameters)
            return
        }
        uiState.sheet.isMerging = false
        uiState.sheet.result = CodeMergeResult(number: detail.number, host: repository.host, targetBranch: detail.targetBranch,
                                               sourceBranch: detail.sourceBranch, deletedSourceBranch: options.deleteSourceBranch)
        analytics.track(.action(.mergePullRequest, on: Self.screen, result: .success, parameters: parameters))
        Log.print.info("[CodeMerge] Merged on \(repository.host.rawValue, privacy: .public) (bypass: \(options.bypassRules, privacy: .public))")
        notificationCenter.post(name: .codePullRequestMerged, object: CodePullRequestMergedEvent(
            accountId: uiState.account.id, repositoryId: repository.id, number: detail.number
        ))
        mergeRefresh = Task { [weak self] in await self?.onReloadPullRequest?() }
    }

    func reloadAfterHeadChange() async {
        uiState.sheet.errorMessage = nil
        uiState.sheet.offersReload = false
        await onReloadPullRequest?()
    }

    func dismissError() {
        uiState.sheet.errorMessage = nil
        uiState.sheet.offersReload = false
    }

    /// The sheet stays with its fields; the failure is explained, or the
    /// read-only sheet opens.
    private func handleFailure(_ error: Error, parameters: [String: AnalyticsValue]) {
        let host = uiState.host
        if let writeError = error as? CodePullRequestWriteError {
            track(failure: AnalyticsFailure(category: .validation, errorCode: writeError.category), parameters: parameters)
            Log.print.error("[CodeMerge] Merge refused: \(writeError.category, privacy: .public)")
            uiState.sheet.errorMessage = CodeMergeCopy.message(for: writeError, host: host)
            uiState.sheet.offersReload = writeError == .headChanged
            switch writeError {
            case .bypassUnsupported:
                bypassSupport.markUnsupported(accountId: uiState.account.id)
                uiState.isBypassUnsupported = true
                uiState.sheet.bypassRules = false
            case .mergeStillProcessing, .mergeQueued:
                // The host took it: the pull request is read again to show
                // where it stands.
                mergeRefresh = Task { [weak self] in await self?.onReloadPullRequest?() }
            default:
                break
            }
            return
        }
        let codeHostError = CodeHostError.from(error)
        track(failure: codeHostError.analyticsFailure, parameters: parameters)
        Log.print.error("[CodeMerge] Merge failed: \(codeHostError.category, privacy: .public)")
        switch codeHostError {
        case .missingScope:
            accessCache.markReadOnly(accountId: uiState.account.id)
            uiState.isKnownReadOnly = true
            uiState.sheet.tokenFlow.showSheet()
        case .actionRejected:
            uiState.sheet.errorMessage = CodeReviewCopy.rejected(host)
        default:
            uiState.sheet.errorMessage = codeHostError.message(host: host)
        }
    }

    // MARK: - Read-only token

    func closeReadOnlySheet(updateToken: Bool) {
        uiState.sheet.tokenFlow.closeSheet(updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        uiState.sheet.tokenFlow.sheetDidDismiss()
    }

    func tokenUpdateDidFinish() async {
        uiState.sheet.tokenFlow.tokenUpdateDidFinish()
        accessCache.remove(accountId: uiState.account.id)
        writer = nil
        uiState.isKnownReadOnly = false
        await loadWriteAccess()
    }

    // MARK: - Helpers

    /// The cached write access, else the writer's probe (stored for the
    /// session).
    private func loadWriteAccess() async {
        let accountId = uiState.account.id
        let repositoryId = uiState.repository.id
        if let known = accessCache.access(accountId: accountId, repositoryId: repositoryId) {
            uiState.isKnownReadOnly = known == .readOnly
            return
        }
        guard let writer = makeWriter() else { return }
        let access = await writer.writeAccess(to: uiState.repository)
        accessCache.store(access, accountId: accountId, repositoryId: repositoryId)
        uiState.isKnownReadOnly = access == .readOnly
    }

    private var isKnownReadOnly: Bool {
        uiState.isKnownReadOnly
            || accessCache.access(accountId: uiState.account.id, repositoryId: uiState.repository.id) == .readOnly
    }

    private func track(failure: AnalyticsFailure, parameters: [String: AnalyticsValue]) {
        analytics.track(.action(.mergePullRequest, on: Self.screen, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }

    private func makeWriter() -> (any CodePullRequestWriting)? {
        if let writer { return writer }
        writer = providers.makePullRequestWriter(for: uiState.account, keychain: keychain)
        return writer
    }
}

// MARK: - Bypass support

/// The accounts whose server can't merge bypassing the rules (a 404 on
/// GitHub's asynchronous merge), for this session: the merge sheet stops
/// offering the bypass for them.
final class CodeMergeBypassSupport: @unchecked Sendable {

    static let shared = CodeMergeBypassSupport()

    private let lock = NSLock()
    private var unsupported: Set<String> = []

    init() {}

    func markUnsupported(accountId: String) {
        lock.withLock { _ = unsupported.insert(accountId) }
    }

    func isUnsupported(accountId: String) -> Bool {
        lock.withLock { unsupported.contains(accountId) }
    }
}
