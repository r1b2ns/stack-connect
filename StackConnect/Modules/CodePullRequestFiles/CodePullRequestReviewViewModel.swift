import Foundation
import StackProtocols

// MARK: - Protocol

/// The review state of one pull request, shared by its detail, its changed
/// files, its diffs and its review sheet: the files, the viewed marks, the
/// pending comments, the conversation's threads, the comment composer, the
/// writes sent at once (a single comment, a reply, a general comment) and
/// the review itself (verdict, summary, pending comments).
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
    /// A pending comment's Delete (tracked on `screen`).
    func deletePending(_ comment: CodeReviewDraftComment, on screen: AnalyticsScreen) async
    /// The pending comments and the summary kept on the device (the
    /// detail's Review button counts them before the files are read).
    func loadPendingReview() async
    /// Reads the files until `path` is among them (a pending comment of the
    /// review sheet opens its diff); `false` when it isn't found.
    func prepareFile(_ path: String) async -> Bool

    // MARK: Review sheet

    /// The Review button of the screen `presenterId` (tracked on `screen`):
    /// the review sheet, presented by that screen only.
    func presentReview(from presenterId: UUID, on screen: AnalyticsScreen)
    /// Cancel, a swipe down, Done: closes the sheet (not while sending).
    func dismissReview()
    /// A verdict picked (Approve and Request changes not on your own pull
    /// request).
    func selectVerdict(_ verdict: CodeReviewSubmissionVerdict)
    /// The summary typed, kept on the device.
    func setSummary(_ summary: String)
    /// Sends the pending comments, the summary and the verdict together.
    /// Drafts are dropped only once the host took the review.
    func submitReview() async
    /// The alert's Reload (the head moved): the pull request read again.
    func reloadAfterHeadChange() async
    func dismissReviewError()

    // MARK: General comment

    /// The conversation's Send: a comment on the pull request itself.
    /// `true` once sent (the field empties); a failure keeps the text.
    func sendGeneralComment(_ text: String) async -> Bool
    func dismissGeneralCommentError()

    // MARK: Read-only token

    /// The read-only sheet's buttons of `write`: "Update Token" or "Not
    /// Now".
    func closeReadOnlySheet(_ write: CodeReviewWrite, updateToken: Bool)
    func readOnlySheetDidDismiss(_ write: CodeReviewWrite)
    /// The reconnect wizard closed: write access is probed again.
    func tokenUpdateDidFinish(_ write: CodeReviewWrite) async
    func dismissError()
    func dismissToast()
}

extension CodePullRequestReviewViewModelProtocol {

    /// The composer's read-only sheet.
    func closeReadOnlySheet(updateToken: Bool) {
        closeReadOnlySheet(.comment, updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        readOnlySheetDidDismiss(.comment)
    }

    func tokenUpdateDidFinish() async {
        await tokenUpdateDidFinish(.comment)
    }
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
    /// The review sheet.
    var submit = CodeReviewSubmitState()
    /// The conversation's composer.
    var generalComment = CodeGeneralCommentState()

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

    // MARK: Review

    /// Reviews are taken while the pull request is open (or a draft): the
    /// Review buttons show then.
    var canReview: Bool { detail.state.isOpen }

    /// Approve and Request changes need someone else's pull request (the
    /// hosts refuse them on your own; Azure DevOps keeps the same rule in
    /// the app). Comment is always there.
    func isAvailable(_ verdict: CodeReviewSubmissionVerdict) -> Bool {
        !(verdict.needsAnotherAuthor && detail.isOwnedByTokenUser)
    }

    /// The verdict the review is sent with: the one picked, or Comment when
    /// it isn't available.
    var selectedVerdict: CodeReviewSubmissionVerdict {
        isAvailable(submit.verdict) ? submit.verdict : .comment
    }

    /// What Submit sends: the verdict, the summary and the pending comments.
    var submission: CodeReviewSubmission {
        CodeReviewSubmission(verdict: selectedVerdict, draft: draft)
    }

    /// Submit is enabled: something to send (Comment needs a summary or a
    /// pending comment), nothing in flight, the pull request still open.
    var canSubmit: Bool { canReview && !submission.isEmpty && !submit.isSubmitting }

    /// The pending comments in file and line order (the review sheet).
    var sortedPendingComments: [CodeReviewDraftComment] {
        draft.comments.sorted {
            ($0.position.path, $0.position.line ?? 0, $0.createdAt) < ($1.position.path, $1.position.line ?? 0, $1.createdAt)
        }
    }

    /// The read-only flow of `write`.
    func tokenFlow(of write: CodeReviewWrite) -> CodeReadOnlyTokenFlow {
        switch write {
        case .comment:        return tokenFlow
        case .review:         return submit.tokenFlow
        case .generalComment: return generalComment.tokenFlow
        }
    }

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
///
/// Phase 4 (Review board): the review sheet sends the pending comments, the
/// summary (kept on the device as it's typed) and the verdict together
/// (`CodePullRequestWriting.submitReview`); the drafts go only once the host
/// took it, then the detail reads the pull request again (your verdict, the
/// new threads). The conversation's composer posts a general comment. Each
/// write has its own read-only sheet (`CodeReviewWrite`).
@MainActor
final class CodePullRequestReviewViewModel: CodePullRequestReviewViewModelProtocol {

    @Published private(set) var uiState: CodePullRequestReviewUiState

    /// Every change of the threads (a sent comment, a refresh), for the
    /// detail's conversation.
    var onThreadsChange: (@MainActor ([CodeReviewThread]) -> Void)?
    /// A review was sent or the head moved: the detail reads the pull
    /// request, its reviewers and its conversation again. Without it, only
    /// the threads are read again.
    var onReviewSubmitted: (@MainActor () async -> Void)?
    /// The threads read again after a write (tests await it).
    private(set) var threadsRefresh: Task<Void, Never>?
    /// The pull request read again after a review (tests await it).
    private(set) var reviewRefresh: Task<Void, Never>?
    /// The summary's write, a moment after the last keystroke or when the
    /// sheet closes (tests await it).
    private(set) var summarySave: Task<Void, Never>?
    /// The summary changed since it was last written.
    private var isSummaryDirty = false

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

    func loadPendingReview() async {
        uiState.draft = withTypedSummary(await draftStore.draft(for: uiState.key))
    }

    func prepareFile(_ path: String) async -> Bool {
        if !uiState.hasLoadedFiles {
            await load()
        }
        var pages = 0
        while !uiState.files.contains(where: { $0.path == path }), uiState.hasMoreFiles, uiState.filesError == nil,
              pages < CodePullRequestReviewUiState.maxFilePages {
            await loadMoreFiles()
            pages += 1
        }
        return uiState.files.contains { $0.path == path }
    }

    private func loadStoredState() async {
        let key = uiState.key
        uiState.draft = withTypedSummary(await draftStore.draft(for: key))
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
        await flushSummary()
        switch composer.mode {
        case .newComment(let position):
            uiState.draft = withTypedSummary(await draftStore.addComment(CodeReviewDraftComment(position: position, body: body), to: key))
            analytics.track(.buttonTap(.addToReview, on: .codePullRequestFileDiff))
        case .editPending(let comment):
            uiState.draft = withTypedSummary(await draftStore.updateComment(id: comment.id, body: body, in: key))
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
        let parameters = hostParameters
        if isKnownReadOnly {
            Log.print.info("[CodeReview] Read-only token: sheet before the call")
            track(action, on: .codePullRequestFileDiff, failure: Self.readOnlyFailure, parameters: parameters)
            uiState.writeAccess = .readOnly
            uiState.tokenFlow.showSheet()
            return
        }
        guard let writer = makeWriter() else {
            track(action, on: .codePullRequestFileDiff, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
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
                await flushSummary()
                uiState.draft = withTypedSummary(await draftStore.removeComment(id: comment.id, from: uiState.key))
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
        switch failure(of: error, action: action, on: .codePullRequestFileDiff, parameters: parameters) {
        case .readOnly:
            uiState.tokenFlow.showSheet()
        case .message(let message, _):
            uiState.errorMessage = message
        }
    }

    func deletePending(_ comment: CodeReviewDraftComment, on screen: AnalyticsScreen) async {
        await flushSummary()
        uiState.draft = withTypedSummary(await draftStore.removeComment(id: comment.id, from: uiState.key))
        analytics.track(.buttonTap(.deletePendingComment, on: screen))
    }

    // MARK: - Review sheet

    func presentReview(from presenterId: UUID, on screen: AnalyticsScreen) {
        guard uiState.canReview, !uiState.submit.isPresented, uiState.composer == nil else { return }
        analytics.track(.buttonTap(.review, on: screen))
        uiState.submit = CodeReviewSubmitState(presenterId: presenterId, verdict: uiState.submit.verdict)
    }

    func dismissReview() {
        guard uiState.submit.isPresented, !uiState.submit.isSubmitting else { return }
        // After a review the next one starts from Comment; a cancelled one
        // keeps the verdict picked.
        let verdict = uiState.submit.result == nil ? uiState.submit.verdict : .comment
        uiState.submit = CodeReviewSubmitState(verdict: verdict)
        if isSummaryDirty {
            summarySave?.cancel()
            summarySave = Task { [weak self] in await self?.saveSummary() }
        }
    }

    func selectVerdict(_ verdict: CodeReviewSubmissionVerdict) {
        guard uiState.isAvailable(verdict), !uiState.submit.isSubmitting, uiState.submit.result == nil,
              verdict != uiState.submit.verdict else { return }
        uiState.submit.verdict = verdict
        analytics.track(.buttonTap(.reviewVerdict, on: .codePullRequestReview,
                                   parameters: [AnalyticsParameterKey.verdict: .string(verdict.analyticsValue)]))
    }

    func setSummary(_ summary: String) {
        guard summary != uiState.draft.summary, !uiState.submit.isSubmitting else { return }
        uiState.draft.summary = summary
        isSummaryDirty = true
        summarySave?.cancel()
        summarySave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await self?.saveSummary()
        }
    }

    func submitReview() async {
        guard uiState.submit.isPresented, uiState.canSubmit else { return }
        let submission = uiState.submission
        let screen = AnalyticsScreen.codePullRequestReview
        let verdictValue = AnalyticsValue.string(submission.verdict.analyticsValue)
        analytics.track(.buttonTap(.submitReview, on: screen, parameters: [AnalyticsParameterKey.verdict: verdictValue]))
        var parameters = hostParameters
        parameters[AnalyticsParameterKey.verdict] = verdictValue
        parameters[AnalyticsParameterKey.count] = .int(submission.comments.count)
        if isKnownReadOnly {
            Log.print.info("[CodeReview] Read-only token: sheet before the review")
            track(.submitReview, on: screen, failure: Self.readOnlyFailure, parameters: parameters)
            uiState.writeAccess = .readOnly
            uiState.submit.tokenFlow.showSheet()
            return
        }
        guard let writer = makeWriter() else {
            track(.submitReview, on: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            uiState.submit.errorMessage = CodeBrowsingCopy.noCredentials
            return
        }
        uiState.submit.isSubmitting = true
        uiState.submit.errorMessage = nil
        uiState.submit.offersReload = false
        // The summary is on the device before the call: a failure keeps it.
        await flushSummary()
        let repository = uiState.repository
        do {
            try await writer.submitReview(submission, on: uiState.detail, in: repository)
        } catch {
            uiState.submit.isSubmitting = false
            switch failure(of: error, action: .submitReview, on: screen, parameters: parameters) {
            case .readOnly:
                uiState.submit.tokenFlow.showSheet()
            case .message(let message, let offersReload):
                uiState.submit.errorMessage = message
                uiState.submit.offersReload = offersReload
            }
            return
        }
        // Only now: the host took the review.
        await flushSummary()
        await draftStore.clear(uiState.key)
        uiState.draft = .empty
        isSummaryDirty = false
        uiState.submit.isSubmitting = false
        uiState.submit.result = CodeReviewSubmitResult(verdict: submission.verdict, commentCount: submission.comments.count,
                                                       host: repository.host)
        analytics.track(.action(.submitReview, on: screen, result: .success, parameters: parameters))
        Log.print.info("[CodeReview] Review sent on \(repository.host.rawValue, privacy: .public)")
        reviewRefresh = Task { [weak self] in await self?.reloadPullRequest() }
    }

    func reloadAfterHeadChange() async {
        uiState.submit.errorMessage = nil
        uiState.submit.offersReload = false
        await reloadPullRequest()
    }

    func dismissReviewError() {
        uiState.submit.errorMessage = nil
        uiState.submit.offersReload = false
    }

    /// The detail reads the pull request again (your verdict, the new
    /// threads); on its own, the threads.
    private func reloadPullRequest() async {
        if let onReviewSubmitted {
            await onReviewSubmitted()
        } else {
            await refreshThreads(notify: true)
        }
    }

    // MARK: - Summary

    /// Writes the summary now when it changed (before any other change of
    /// the pending review, so the two never overlap).
    private func flushSummary() async {
        if let pending = summarySave {
            pending.cancel()
            await pending.value
            summarySave = nil
        }
        await saveSummary()
    }

    private func saveSummary() async {
        guard isSummaryDirty else { return }
        isSummaryDirty = false
        await draftStore.setSummary(uiState.draft.summary, for: uiState.key)
    }

    /// `draft` as stored, with a summary typed since and not written yet.
    private func withTypedSummary(_ draft: CodeReviewDraft) -> CodeReviewDraft {
        guard isSummaryDirty else { return draft }
        var draft = draft
        draft.summary = uiState.draft.summary
        return draft
    }

    // MARK: - General comment

    func sendGeneralComment(_ text: String) async -> Bool {
        guard !uiState.generalComment.isSending, let body = Self.trimmed(text) else { return false }
        let screen = AnalyticsScreen.codePullRequestDetail
        analytics.track(.buttonTap(.sendGeneralComment, on: screen))
        let parameters = hostParameters
        if isKnownReadOnly {
            Log.print.info("[CodeReview] Read-only token: sheet before the general comment")
            track(.postGeneralComment, on: screen, failure: Self.readOnlyFailure, parameters: parameters)
            uiState.writeAccess = .readOnly
            uiState.generalComment.tokenFlow.showSheet()
            return false
        }
        guard let writer = makeWriter() else {
            track(.postGeneralComment, on: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            uiState.generalComment.errorMessage = CodeBrowsingCopy.noCredentials
            return false
        }
        uiState.generalComment.isSending = true
        uiState.generalComment.errorMessage = nil
        let repository = uiState.repository
        do {
            let comment = try await writer.postGeneralComment(body, on: uiState.detail, in: repository)
            uiState.generalComment.isSending = false
            // GitHub threads only review comments: its general comments take
            // no reply (the read after fixes it anyway).
            insert(CodeReviewThread(id: comment.id, kind: .general, position: nil, comments: [comment], isResolved: nil,
                                    canReply: repository.host != .github))
            uiState.toast = ToastMessage(CodeReviewCopy.commentSent)
            analytics.track(.action(.postGeneralComment, on: screen, result: .success, parameters: parameters))
            Log.print.info("[CodeReview] General comment sent on \(repository.host.rawValue, privacy: .public)")
            threadsRefresh = Task { [weak self] in await self?.refreshThreads(notify: true) }
            return true
        } catch {
            uiState.generalComment.isSending = false
            switch failure(of: error, action: .postGeneralComment, on: screen, parameters: parameters) {
            case .readOnly:
                uiState.generalComment.tokenFlow.showSheet()
            case .message(let message, _):
                uiState.generalComment.errorMessage = message
            }
            return false
        }
    }

    func dismissGeneralCommentError() {
        uiState.generalComment.errorMessage = nil
    }

    // MARK: - Read-only token

    func closeReadOnlySheet(_ write: CodeReviewWrite, updateToken: Bool) {
        changeTokenFlow(of: write) { $0.closeSheet(updateToken: updateToken) }
    }

    func readOnlySheetDidDismiss(_ write: CodeReviewWrite) {
        changeTokenFlow(of: write) { $0.sheetDidDismiss() }
    }

    func tokenUpdateDidFinish(_ write: CodeReviewWrite) async {
        changeTokenFlow(of: write) { $0.tokenUpdateDidFinish() }
        accessCache.remove(accountId: uiState.account.id)
        writer = nil
        reader = nil
        uiState.writeAccess = .unknown
        await loadWriteAccess()
    }

    private func changeTokenFlow(of write: CodeReviewWrite, _ change: (inout CodeReadOnlyTokenFlow) -> Void) {
        switch write {
        case .comment:        change(&uiState.tokenFlow)
        case .review:         change(&uiState.submit.tokenFlow)
        case .generalComment: change(&uiState.generalComment.tokenFlow)
        }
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

    // MARK: - Write failures

    /// What a failed write leads to.
    private enum WriteFailure {
        /// The token only reads: the write's read-only sheet.
        case readOnly
        /// Explained in an alert (`offersReload`: the head moved).
        case message(String, offersReload: Bool)
    }

    /// Tracks and classifies a failed write; a 403 marks the account
    /// read-only.
    private func failure(of error: Error, action: AnalyticsAction, on screen: AnalyticsScreen,
                         parameters: [String: AnalyticsValue]) -> WriteFailure {
        let host = uiState.host
        // Checked first: `CodeHostError.from` would read it as a network
        // failure.
        if let writeError = error as? CodePullRequestWriteError {
            track(action, on: screen, failure: AnalyticsFailure(category: .validation, errorCode: writeError.category), parameters: parameters)
            Log.print.error("[CodeReview] \(action.rawValue, privacy: .public) refused: \(writeError.category, privacy: .public)")
            return .message(CodeReviewCopy.message(for: writeError, host: host), offersReload: writeError == .headChanged)
        }
        let codeHostError = CodeHostError.from(error)
        track(action, on: screen, failure: codeHostError.analyticsFailure, parameters: parameters)
        Log.print.error("[CodeReview] \(action.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
        switch codeHostError {
        case .missingScope:
            accessCache.markReadOnly(accountId: uiState.account.id)
            uiState.writeAccess = .readOnly
            return .readOnly
        case .actionRejected:
            return .message(CodeReviewCopy.rejected(host), offersReload: false)
        default:
            return .message(codeHostError.message(host: host), offersReload: false)
        }
    }

    // MARK: - Helpers

    /// The token is known to only read (this account, or this screen's
    /// probe): the read-only sheet before any call.
    private var isKnownReadOnly: Bool {
        accessCache.access(accountId: uiState.account.id, repositoryId: uiState.repository.id) == .readOnly
            || uiState.writeAccess == .readOnly
    }

    private var hostParameters: [String: AnalyticsValue] {
        [AnalyticsParameterKey.kind: .string(uiState.host.providerType.rawValue)]
    }

    private static let readOnlyFailure = AnalyticsFailure(category: .forbidden, errorCode: "read_only")

    private func track(_ action: AnalyticsAction, on screen: AnalyticsScreen, failure: AnalyticsFailure,
                       parameters: [String: AnalyticsValue]) {
        analytics.track(.action(action, on: screen, result: .failure,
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
