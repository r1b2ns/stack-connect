import Foundation
import StackProtocols

// MARK: - Protocol

/// The review state of one pull request, shared by its changed files, its
/// diffs and (phase 4) its review sheet: the files, the viewed marks, the
/// pending comments, the conversation's threads, the comment composer and
/// the writes sent at once (a single comment, a reply).
@MainActor
protocol CodePullRequestReviewViewModelProtocol: ObservableObject {
    var uiState: CodePullRequestReviewUiState { get }
    /// First appearance only: the pending review and viewed marks, the
    /// first page of files, the threads (unless the detail had them) and
    /// the token's write access.
    func load() async
    /// Pull to refresh: the files from the first page, the threads.
    func refresh() async
    /// The next page of files, if any.
    func loadMoreFiles() async
    /// Every page (the diff's previous / next go through every file).
    func loadAllFiles() async
    /// Marks `path` viewed or not, for the current head (tracked on
    /// `screen`).
    func setViewed(_ viewed: Bool, path: String, on screen: AnalyticsScreen) async
    /// A diff line was tapped: the composer for a new comment on it.
    func startComment(on row: CodeDiffRow, in file: CodeFileChange)
    /// A pending comment's Edit: the composer with its text.
    func startEditing(_ comment: CodeReviewDraftComment, row: CodeDiffRow?)
    /// A thread's Reply: the composer for a reply.
    func startReply(to thread: CodeReviewThread, row: CodeDiffRow?)
    func cancelComposer()
    /// "Add to Review" (a new comment) or "Save" (an edited one): kept on
    /// the device, sent with the review.
    func addToReview(_ text: String) async
    /// "Send Now, Without a Review" (a new or pending comment) or "Send
    /// Reply": sent at once. A failure keeps the composer and its text.
    func sendNow(_ text: String) async
    func deletePending(_ comment: CodeReviewDraftComment) async
    /// The Review button (phase 4 presents the review sheet).
    func presentReview()
    /// The read-only sheet's buttons: "Update Token" or "Not Now".
    func closeReadOnlySheet(updateToken: Bool)
    func readOnlySheetDidDismiss()
    /// The reconnect wizard closed: write access is probed again.
    func tokenUpdateDidFinish() async
    func dismissError()
    func dismissToast()
}

// MARK: - Composer

/// The line a comment is about, shown on top of the composer.
struct CodeReviewComposerLine: Equatable {
    let number: Int
    let kind: CodeDiffRow.Kind
    let text: String

    init(row: CodeDiffRow) {
        number = row.number
        kind = row.kind
        text = row.text
    }
}

/// What the comment composer writes (Files board: tap a line → the sheet).
struct CodeReviewComposer: Identifiable, Equatable {

    enum Mode: Equatable {
        /// A comment on a diff line: Add to Review, or Send Now.
        case newComment(CodeReviewLinePosition)
        /// A pending comment: Save, or Send Now.
        case editPending(CodeReviewDraftComment)
        /// A reply to a thread, sent at once.
        case reply(CodeReviewThread)
    }

    let id = UUID()
    let mode: Mode
    /// The line, when the diff row is known.
    let line: CodeReviewComposerLine?
    /// The row outlined while the composer is open.
    let rowId: Int?
    /// The editor's text when it opens.
    let initialText: String

    /// Comments can be kept pending; replies are only sent at once.
    var canAddToReview: Bool {
        if case .reply = mode { return false }
        return true
    }

    /// The commented line's number (the reply's thread line).
    var lineNumber: Int? {
        switch mode {
        case .newComment(let position):  return line?.number ?? position.line
        case .editPending(let comment):  return line?.number ?? comment.position.line
        case .reply(let thread):         return line?.number ?? thread.position?.line
        }
    }
}

// MARK: - UiState

struct CodePullRequestReviewUiState {
    /// Phase 4 (review sheet) turns the Review button on.
    static let isReviewAvailable = false
    /// The most pages of files read for the diff's previous / next (GitHub
    /// stops at 3000 files).
    static let maxFilePages = 30

    let repository: CodeRepository
    let account: AccountModel
    var detail: CodePullRequestDetail
    var files: [CodeFileChange] = []
    var nextCursor: String?
    var isLoadingFiles = false
    var hasLoadedFiles = false
    /// The files couldn't be read (the first page: full screen; the next
    /// ones: under the list).
    var filesError: String?
    /// Marked viewed at the current head.
    var viewedPaths: Set<String> = []
    var draft: CodeReviewDraft = .empty
    /// The conversation; `nil` until read.
    var threads: [CodeReviewThread]?
    var writeAccess: CodeHostWriteAccess = .unknown
    var composer: CodeReviewComposer?
    /// A comment or reply in flight.
    var isSending = false
    /// "This token only reads" → "Update Token" → wizard.
    var tokenFlow = CodeReadOnlyTokenFlow()
    /// A failed write, in the composer's alert.
    var errorMessage: String?
    var toast: ToastMessage?

    init(repository: CodeRepository, account: AccountModel, detail: CodePullRequestDetail, threads: [CodeReviewThread]?) {
        self.repository = repository
        self.account = account
        self.detail = detail
        self.threads = threads
    }

    var key: CodePullRequestKey { CodePullRequestKey(accountId: account.id, repository: repository, number: detail.number) }
    var host: CodeHostKind { repository.host }
    var hasMoreFiles: Bool { nextCursor != nil }
    /// Every file the pull request changes: the host's count while pages
    /// are left, else the files read.
    var fileCount: Int { hasMoreFiles ? max(files.count, detail.changedFilesCount ?? 0) : files.count }
    var viewedCount: Int { files.filter { viewedPaths.contains($0.path) }.count }
    var pendingCount: Int { draft.comments.count }
    /// Azure DevOps doesn't count lines: no +/− then.
    var showsLineCounts: Bool { !files.isEmpty && files.allSatisfy { $0.additions != nil && $0.deletions != nil } }

    func isViewed(_ path: String) -> Bool { viewedPaths.contains(path) }

    /// The line threads of `path`.
    func threads(on path: String) -> [CodeReviewThread] {
        (threads ?? []).filter { $0.kind == .line && $0.position?.path == path }
    }

    func pendingComments(on path: String) -> [CodeReviewDraftComment] {
        draft.comments(on: path)
    }

    /// Where `file`'s threads and pending comments go among `rows`.
    func annotations(for file: CodeFileChange, rows: CodeDiffRows?) -> CodeReviewFileAnnotations {
        CodeReviewFileAnnotations.make(path: file.path, rows: rows?.all ?? [], threads: threads ?? [], pending: draft.comments)
    }
}

// MARK: - Implementation

/// Pull request reviews, phase 3 (plan `pull-request-reviews.md`, Files
/// board). Owned by the pull request detail (`CodePullRequestDetailViewModel.review`)
/// and handed to the files and diff screens by their routes. Files are read
/// 100 at a time; viewed marks and pending comments live on the device
/// (`CodeReviewDraftStoring`, viewed marks start over on a new head); a
/// single comment and a reply go through the writer at once, behind the
/// token's write permission (`CodeHostWriteAccessCache.pullRequests`; a 403
/// marks the account read-only and opens "This token only reads"). A failed
/// write never loses the text: the composer stays open.
@MainActor
final class CodePullRequestReviewViewModel: CodePullRequestReviewViewModelProtocol {

    @Published private(set) var uiState: CodePullRequestReviewUiState

    /// Every change of the threads (a sent comment, a refresh), for the
    /// detail's conversation.
    var onThreadsChange: (@MainActor ([CodeReviewThread]) -> Void)?
    /// The threads read again after a write (tests await it).
    private(set) var threadsRefresh: Task<Void, Never>?

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let draftStore: CodeReviewDraftStoring
    private let accessCache: CodeHostWriteAccessCache
    private var reader: (any CodePullRequestReading)?
    private var writer: (any CodePullRequestWriting)?

    init(
        detail: CodePullRequestDetail,
        repository: CodeRepository,
        account: AccountModel,
        threads: [CodeReviewThread]? = nil,
        draftStore: CodeReviewDraftStoring,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        self.uiState = CodePullRequestReviewUiState(repository: repository, account: account, detail: detail, threads: threads)
        self.draftStore = draftStore
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.accessCache = accessCache ?? .pullRequests
    }

    // MARK: - Detail updates

    /// The detail was read again: a new head starts the viewed marks over.
    func update(detail: CodePullRequestDetail) async {
        let headChanged = detail.headSHA != uiState.detail.headSHA
        uiState.detail = detail
        if headChanged {
            uiState.viewedPaths = await draftStore.viewedFiles(for: uiState.key, headSHA: detail.headSHA)
        }
    }

    /// The detail read the conversation.
    func setThreads(_ threads: [CodeReviewThread]) {
        uiState.threads = threads
    }

    // MARK: - Loading

    func load() async {
        guard !uiState.hasLoadedFiles, !uiState.isLoadingFiles else { return }
        await loadStoredState()
        await readFirstPage()
        if uiState.threads == nil {
            await refreshThreads(notify: true)
        }
        await loadWriteAccess()
    }

    func refresh() async {
        await loadStoredState()
        await readFirstPage()
        await refreshThreads(notify: true)
    }

    func loadMoreFiles() async {
        guard let cursor = uiState.nextCursor, !uiState.isLoadingFiles else { return }
        await readPage(cursor: cursor)
    }

    func loadAllFiles() async {
        var pages = (uiState.files.count + CodePullRequestReviewLimits.filesPageSize - 1) / CodePullRequestReviewLimits.filesPageSize
        while uiState.hasMoreFiles, uiState.filesError == nil, pages < CodePullRequestReviewUiState.maxFilePages {
            await loadMoreFiles()
            pages += 1
        }
    }

    private func loadStoredState() async {
        let key = uiState.key
        uiState.draft = await draftStore.draft(for: key)
        uiState.viewedPaths = await draftStore.viewedFiles(for: key, headSHA: uiState.detail.headSHA)
    }

    private func readFirstPage() async {
        uiState.nextCursor = nil
        await readPage(cursor: nil)
    }

    private func readPage(cursor: String?) async {
        guard let reader = makeReader() else {
            uiState.filesError = CodeBrowsingCopy.noCredentials
            uiState.hasLoadedFiles = true
            return
        }
        uiState.isLoadingFiles = true
        defer {
            uiState.isLoadingFiles = false
            uiState.hasLoadedFiles = true
        }
        do {
            let page = try await reader.changedFiles(of: uiState.detail, in: uiState.repository, cursor: cursor)
            if cursor == nil {
                uiState.files = page.items
            } else {
                let known = Set(uiState.files.map(\.path))
                uiState.files += page.items.filter { !known.contains($0.path) }
            }
            uiState.nextCursor = page.nextCursor
            uiState.filesError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeReview] Files failed: \(codeHostError.category, privacy: .public)")
            uiState.filesError = codeHostError.message(host: uiState.host)
        }
    }

    /// The conversation again, best effort (a failure keeps the threads).
    private func refreshThreads(notify: Bool) async {
        guard let reader = makeReader() else { return }
        do {
            let threads = try await reader.conversation(of: uiState.detail, in: uiState.repository, viewer: nil)
            uiState.threads = threads
            if notify { onThreadsChange?(threads) }
        } catch {
            Log.print.error("[CodeReview] Threads failed: \(CodeHostError.from(error).category, privacy: .public)")
        }
    }

    private func loadWriteAccess() async {
        if let known = accessCache.access(accountId: uiState.account.id, repositoryId: uiState.repository.id) {
            uiState.writeAccess = known
            return
        }
        guard let writer = makeWriter() else { return }
        let access = await writer.writeAccess(to: uiState.repository)
        accessCache.store(access, accountId: uiState.account.id, repositoryId: uiState.repository.id)
        uiState.writeAccess = access
    }

    // MARK: - Viewed

    func setViewed(_ viewed: Bool, path: String, on screen: AnalyticsScreen) async {
        guard viewed != uiState.isViewed(path) else { return }
        if viewed {
            uiState.viewedPaths.insert(path)
        } else {
            uiState.viewedPaths.remove(path)
        }
        analytics.track(.buttonTap(.fileViewed, on: screen, parameters: [AnalyticsParameterKey.viewed: .bool(viewed)]))
        await draftStore.setViewed(path, viewed: viewed, for: uiState.key, headSHA: uiState.detail.headSHA)
    }

    // MARK: - Composer

    func startComment(on row: CodeDiffRow, in file: CodeFileChange) {
        guard !uiState.isSending, let position = CodeReviewLinePosition(row: row, file: file) else { return }
        uiState.composer = CodeReviewComposer(mode: .newComment(position), line: CodeReviewComposerLine(row: row), rowId: row.id,
                                              initialText: "")
        analytics.track(.buttonTap(.reviewLineComment, on: .codePullRequestFileDiff))
    }

    func startEditing(_ comment: CodeReviewDraftComment, row: CodeDiffRow?) {
        guard !uiState.isSending else { return }
        uiState.composer = CodeReviewComposer(mode: .editPending(comment), line: row.map(CodeReviewComposerLine.init), rowId: row?.id,
                                              initialText: comment.body)
        analytics.track(.buttonTap(.editPendingComment, on: .codePullRequestFileDiff))
    }

    func startReply(to thread: CodeReviewThread, row: CodeDiffRow?) {
        guard !uiState.isSending else { return }
        uiState.composer = CodeReviewComposer(mode: .reply(thread), line: row.map(CodeReviewComposerLine.init), rowId: row?.id,
                                              initialText: "")
        analytics.track(.buttonTap(.replyThread, on: .codePullRequestFileDiff))
    }

    func cancelComposer() {
        guard !uiState.isSending else { return }
        uiState.composer = nil
        uiState.errorMessage = nil
    }

    func addToReview(_ text: String) async {
        guard let composer = uiState.composer, !uiState.isSending, let body = Self.trimmed(text) else { return }
        let key = uiState.key
        switch composer.mode {
        case .newComment(let position):
            uiState.draft = await draftStore.addComment(CodeReviewDraftComment(position: position, body: body), to: key)
            analytics.track(.buttonTap(.addToReview, on: .codePullRequestFileDiff))
        case .editPending(let comment):
            uiState.draft = await draftStore.updateComment(id: comment.id, body: body, in: key)
        case .reply:
            return
        }
        uiState.composer = nil
    }

    func sendNow(_ text: String) async {
        guard let composer = uiState.composer, !uiState.isSending, let body = Self.trimmed(text) else { return }
        let action: AnalyticsAction
        if case .reply = composer.mode {
            action = .replyReviewThread
        } else {
            action = .sendReviewComment
            analytics.track(.buttonTap(.sendCommentNow, on: .codePullRequestFileDiff))
        }
        let parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(uiState.host.providerType.rawValue)]
        if accessCache.access(accountId: uiState.account.id, repositoryId: uiState.repository.id) == .readOnly
            || uiState.writeAccess == .readOnly {
            Log.print.info("[CodeReview] Read-only token: sheet before the call")
            track(action, failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            uiState.writeAccess = .readOnly
            uiState.tokenFlow.showSheet()
            return
        }
        guard let writer = makeWriter() else {
            track(action, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            uiState.errorMessage = CodeBrowsingCopy.noCredentials
            return
        }
        uiState.isSending = true
        uiState.errorMessage = nil
        let detail = uiState.detail
        let repository = uiState.repository
        do {
            switch composer.mode {
            case .newComment(let position):
                let thread = try await writer.addComment(body, at: position, on: detail, in: repository)
                insert(thread)
                uiState.toast = ToastMessage(CodeReviewCopy.commentSent)
            case .editPending(let comment):
                let thread = try await writer.addComment(body, at: comment.position, on: detail, in: repository)
                insert(thread)
                uiState.draft = await draftStore.removeComment(id: comment.id, from: uiState.key)
                uiState.toast = ToastMessage(CodeReviewCopy.commentSent)
            case .reply(let thread):
                let comment = try await writer.reply(body, to: thread, on: detail, in: repository)
                append(comment, to: thread)
                uiState.toast = ToastMessage(CodeReviewCopy.replySent)
            }
            uiState.isSending = false
            uiState.composer = nil
            analytics.track(.action(action, on: .codePullRequestFileDiff, result: .success, parameters: parameters))
            Log.print.info("[CodeReview] \(action.rawValue, privacy: .public) done on \(repository.host.rawValue, privacy: .public)")
            threadsRefresh = Task { [weak self] in await self?.refreshThreads(notify: true) }
        } catch {
            uiState.isSending = false
            handleWriteFailure(error, action: action, parameters: parameters)
        }
    }

    /// The composer stays open with its text; the failure is explained, or
    /// the read-only sheet opens.
    private func handleWriteFailure(_ error: Error, action: AnalyticsAction, parameters: [String: AnalyticsValue]) {
        let host = uiState.host
        // Checked first: `CodeHostError.from` would read it as a network
        // failure.
        if let writeError = error as? CodePullRequestWriteError {
            track(action, failure: AnalyticsFailure(category: .validation, errorCode: writeError.category), parameters: parameters)
            Log.print.error("[CodeReview] \(action.rawValue, privacy: .public) refused: \(writeError.category, privacy: .public)")
            uiState.errorMessage = CodeReviewCopy.message(for: writeError, host: host)
            return
        }
        let codeHostError = CodeHostError.from(error)
        track(action, failure: codeHostError.analyticsFailure, parameters: parameters)
        Log.print.error("[CodeReview] \(action.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
        switch codeHostError {
        case .missingScope:
            accessCache.markReadOnly(accountId: uiState.account.id)
            uiState.writeAccess = .readOnly
            uiState.tokenFlow.showSheet()
        case .actionRejected:
            uiState.errorMessage = CodeReviewCopy.rejected(host)
        default:
            uiState.errorMessage = codeHostError.message(host: host)
        }
    }

    func deletePending(_ comment: CodeReviewDraftComment) async {
        uiState.draft = await draftStore.removeComment(id: comment.id, from: uiState.key)
        analytics.track(.buttonTap(.deletePendingComment, on: .codePullRequestFileDiff))
    }

    func presentReview() {
        // Phase 4: the review sheet (pending comments, summary, verdict).
        guard CodePullRequestReviewUiState.isReviewAvailable else { return }
    }

    // MARK: - Read-only token

    func closeReadOnlySheet(updateToken: Bool) {
        uiState.tokenFlow.closeSheet(updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        uiState.tokenFlow.sheetDidDismiss()
    }

    func tokenUpdateDidFinish() async {
        uiState.tokenFlow.tokenUpdateDidFinish()
        accessCache.remove(accountId: uiState.account.id)
        writer = nil
        reader = nil
        uiState.writeAccess = .unknown
        await loadWriteAccess()
    }

    func dismissError() {
        uiState.errorMessage = nil
    }

    func dismissToast() {
        uiState.toast = nil
    }

    // MARK: - Threads

    private func insert(_ thread: CodeReviewThread) {
        var threads = uiState.threads ?? []
        threads.removeAll { $0.id == thread.id }
        threads.append(thread)
        uiState.threads = threads
        onThreadsChange?(threads)
    }

    /// `comment` under `thread`; a thread that takes no reply was answered
    /// with a general comment (`CodePullRequestWriting.reply`).
    private func append(_ comment: CodeReviewComment, to thread: CodeReviewThread) {
        var threads = uiState.threads ?? []
        if thread.canReply, let index = threads.firstIndex(where: { $0.id == thread.id }) {
            threads[index].comments.append(comment)
        } else {
            threads.append(CodeReviewThread(id: comment.id, kind: .general, position: nil, comments: [comment],
                                            isResolved: nil, canReply: false))
        }
        uiState.threads = threads
        onThreadsChange?(threads)
    }

    // MARK: - Helpers

    private func track(_ action: AnalyticsAction, failure: AnalyticsFailure, parameters: [String: AnalyticsValue]) {
        analytics.track(.action(action, on: .codePullRequestFileDiff, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }

    private static func trimmed(_ text: String) -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    private func makeReader() -> (any CodePullRequestReading)? {
        if let reader { return reader }
        reader = providers.makePullRequestReader(for: uiState.account, keychain: keychain)
        return reader
    }

    private func makeWriter() -> (any CodePullRequestWriting)? {
        if let writer { return writer }
        writer = providers.makePullRequestWriter(for: uiState.account, keychain: keychain)
        return writer
    }
}
