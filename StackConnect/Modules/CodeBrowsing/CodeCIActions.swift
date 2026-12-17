import Combine
import Foundation
import StackProtocols

// CI write actions (plan `code-navigation.md`, phase 5, flag
// `codeHostCIWrites`): restart the failed jobs or a whole run, cancel a live
// run, run a workflow by hand. Shared by the run detail, the repository home
// and the Runs screen:
//
// - `CodeHostWriteAccessCache` remembers, for the session, whether an
//   account's token may write (probed, or learned from a 403);
// - `CodeCIActionRunner` performs one action (read-only check, the call,
//   analytics, the 403 → read-only rule);
// - `CodeCIActionCenter` is the presentation state around it: confirmation,
//   in-flight, "This token only reads" sheet, "Update Token" wizard, error
//   alert, toast (`.codeCIActions(_:)` presents them; each write button
//   anchors its own confirmation with `.codeCIConfirmation(_:for:)`).

// MARK: - Write access cache

/// Whether each account's token may write CI, for this session only: what
/// the host said up front (`CodeHostCIWriting.writeAccess`), or read-only
/// once a write answered 403. Cleared when the accounts change (a token was
/// replaced: `AccountsChange`), so the next action probes again.
@MainActor
final class CodeHostWriteAccessCache {

    static let shared = CodeHostWriteAccessCache()
    /// Pull request comments, reviews and merges: apart from CI's, as a
    /// token may write one and not the other (GitHub fine-grained
    /// permissions Actions / Pull requests).
    static let pullRequests = CodeHostWriteAccessCache()
    /// Star, watch and fork (plan `code-repositories-and-feed.md`, phase
    /// 4): the user's own permissions (GitHub Starring / Watching /
    /// Administration), apart from CI's and pull requests'.
    static let discovery = CodeHostWriteAccessCache()
    /// Create, edit, close and comment on issues / work items (plan phase
    /// 5): apart from the others, as a token may write issues and nothing
    /// else (GitHub fine-grained "Issues", Azure DevOps "Work Items").
    static let issues = CodeHostWriteAccessCache()
    /// Mark read / done in the Feed's inbox (plan phase 6): account-wide
    /// (the inbox isn't per repository: `markReadOnly(accountId:)` only).
    static let inbox = CodeHostWriteAccessCache()
    /// Create tags and releases (Code › Tags / Releases "+"): the
    /// repository's contents (GitHub "Contents", GitLab `api` + Developer,
    /// Azure DevOps "Code" + "Create tag"), apart from the others.
    static let releases = CodeHostWriteAccessCache()
    /// Repository settings (repository home "…" › Repository Settings):
    /// admin-level writes (GitHub "Administration", GitLab `api` +
    /// Maintainer, Azure DevOps "Code (manage)"), apart from the others.
    static let settings = CodeHostWriteAccessCache()

    private var byRepository: [String: CodeHostWriteAccess] = [:]
    private var readOnlyAccounts: Set<String> = []
    private var cancellable: AnyCancellable?

    init(notificationCenter: NotificationCenter = .default) {
        cancellable = notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.removeAll() }
            }
    }

    private static func key(accountId: String, repositoryId: String) -> String {
        "\(accountId)|\(repositoryId)"
    }

    /// What is known for `repository` of `accountId`, `nil` when not probed.
    func access(accountId: String, repositoryId: String) -> CodeHostWriteAccess? {
        if readOnlyAccounts.contains(accountId) { return .readOnly }
        return byRepository[Self.key(accountId: accountId, repositoryId: repositoryId)]
    }

    func store(_ access: CodeHostWriteAccess, accountId: String, repositoryId: String) {
        byRepository[Self.key(accountId: accountId, repositoryId: repositoryId)] = access
    }

    /// A write answered 403: the account only reads, every repository.
    func markReadOnly(accountId: String) {
        readOnlyAccounts.insert(accountId)
    }

    /// The account's token was replaced: probe again.
    func remove(accountId: String) {
        readOnlyAccounts.remove(accountId)
        byRepository = byRepository.filter { !$0.key.hasPrefix("\(accountId)|") }
    }

    func removeAll() {
        byRepository = [:]
        readOnlyAccounts = []
    }
}

// MARK: - Actions

/// One CI write action.
enum CodeCIAction: Sendable {
    case restartFailed(CodePipelineRun)
    case restartAll(CodePipelineRun)
    case cancel(CodePipelineRun)
    /// Runs `workflow` on a branch or a tag.
    case dispatch(CodeWorkflow, ref: CodeRef, inputs: [String: String])

    var analyticsAction: AnalyticsAction {
        switch self {
        case .restartFailed: return .restartFailedJobs
        case .restartAll:    return .restartAllJobs
        case .cancel:        return .cancelRun
        case .dispatch:      return .runWorkflow
        }
    }
}

/// How an action ended.
enum CodeCIActionOutcome: Equatable, Sendable {
    /// Done. A run when the host returned one (GitLab / Azure DevOps restart
    /// all, a dispatch).
    case succeeded(CodePipelineRun?)
    /// The token only reads: the "This token only reads" sheet.
    case needsWriteAccess
    case failed(CodeHostError)
}

/// Performs CI write actions for one account and repository: refuses at once
/// when the token is known to only read, sends the call, learns read-only
/// from a 403, tracks the action (`kind`, result, error category).
@MainActor
final class CodeCIActionRunner {

    let account: AccountModel
    let repository: CodeRepository
    /// The flag (`FeatureFlags.allowsCodeHostCIWrites`), read live: `false`
    /// hides every write button and makes every action a no-op.
    var isEnabled: Bool { featureFlags.allowsCodeHostCIWrites }

    private let featureFlags: FeatureFlags
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let accessCache: CodeHostWriteAccessCache
    private var writer: (any CodeHostCIWriting)?

    init(
        account: AccountModel,
        repository: CodeRepository,
        featureFlags: FeatureFlags = .shared,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        self.account = account
        self.repository = repository
        self.featureFlags = featureFlags
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.accessCache = accessCache ?? .shared
    }

    /// Cached, else asked to the host (never throws); `.unknown` without a
    /// writer.
    func writeAccess() async -> CodeHostWriteAccess {
        if let known = accessCache.access(accountId: account.id, repositoryId: repository.id) { return known }
        guard isEnabled, let writer = makeWriter() else { return .unknown }
        let access = await writer.writeAccess(to: repository)
        accessCache.store(access, accountId: account.id, repositoryId: repository.id)
        return access
    }

    /// Without a call: the token is known to only read.
    var isKnownReadOnly: Bool {
        accessCache.access(accountId: account.id, repositoryId: repository.id) == .readOnly
    }

    /// The token was replaced: forget what was known and probe again.
    func tokenChanged() async -> CodeHostWriteAccess {
        accessCache.remove(accountId: account.id)
        writer = nil
        return await writeAccess()
    }

    func perform(_ action: CodeCIAction, screen: AnalyticsScreen, extraParameters: [String: AnalyticsValue] = [:]) async -> CodeCIActionOutcome {
        var parameters = extraParameters
        parameters[AnalyticsParameterKey.kind] = .string(repository.host.providerType.rawValue)
        guard isEnabled else { return .failed(.actionRejected) }
        if isKnownReadOnly {
            track(action, screen: screen, failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            return .needsWriteAccess
        }
        guard let writer = makeWriter() else {
            track(action, screen: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            return .failed(.invalidToken)
        }
        let repository = repository
        do {
            let run: CodePipelineRun?
            switch action {
            case .restartFailed(let target):
                try await writer.restartFailedJobs(of: target, in: repository)
                run = nil
            case .restartAll(let target):
                run = try await writer.restartAllJobs(of: target, in: repository)
            case .cancel(let target):
                try await writer.cancel(target, in: repository)
                run = nil
            case .dispatch(let workflow, let ref, let inputs):
                run = try await writer.dispatch(workflow, ref: ref, inputs: inputs, in: repository)
            }
            analytics.track(.action(action.analyticsAction, on: screen, result: .success, parameters: parameters))
            Log.print.info("[CodeCIActions] \(action.analyticsAction.rawValue, privacy: .public) done on \(repository.host.rawValue, privacy: .public)")
            return .succeeded(run)
        } catch {
            let codeHostError = CodeHostError.from(error)
            track(action, screen: screen, failure: codeHostError.analyticsFailure, parameters: parameters)
            Log.print.error("[CodeCIActions] \(action.analyticsAction.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                return .needsWriteAccess
            }
            return .failed(codeHostError)
        }
    }

    private func track(_ action: CodeCIAction, screen: AnalyticsScreen, failure: AnalyticsFailure, parameters: [String: AnalyticsValue]) {
        analytics.track(.action(action.analyticsAction, on: screen, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }

    private func makeWriter() -> (any CodeHostCIWriting)? {
        if let writer { return writer }
        writer = providers.makeCIWriter(for: account, keychain: keychain)
        return writer
    }
}

// MARK: - Presentation state

/// What a run action asks before it runs.
struct CodeCIConfirmation: Identifiable, Equatable {
    enum Kind: String, Equatable {
        case restartFailed, restartAll, cancel
    }

    let kind: Kind
    let title: String
    let message: String
    let confirmTitle: String
    /// Cancel Run: the confirm button is destructive.
    var isDestructive: Bool { kind == .cancel }

    var id: Kind { kind }

    /// The anchored dialog's content (`View.codeCIConfirmation(_:for:)`).
    var stackConfirmation: StackConfirmation {
        StackConfirmation(title: title, message: message, confirmTitle: confirmTitle, isDestructive: isDestructive,
                          cancelTitle: kind == .cancel ? CodeCIActionsCopy.keepRunning : CodeCIActionsCopy.cancel,
                          confirmIdentifier: "codeCI.confirm")
    }
}

struct CodeCIActionState: Equatable {
    /// The flag is ON: write buttons show.
    var isEnabled = false
    var writeAccess: CodeHostWriteAccess = .unknown
    /// The confirmation on screen.
    var confirmation: CodeCIConfirmation?
    /// A call is in flight: the write buttons are disabled.
    var isPerforming = false
    /// "This token only reads" → "Update Token" → the wizard.
    var tokenFlow = CodeReadOnlyTokenFlow()
    /// Any other failure, in an alert.
    var errorMessage: String?
    var toast: ToastMessage?

    /// The confirmation on screen when it is `kind`'s: each write button
    /// anchors only its own (on iOS 26 a popover points at that button).
    func confirmation(for kind: CodeCIConfirmation.Kind) -> CodeCIConfirmation? {
        confirmation?.kind == kind ? confirmation : nil
    }

    func isConfirming(_ kind: CodeCIConfirmation.Kind) -> Bool {
        confirmation(for: kind) != nil
    }

    var isShowingReadOnlySheet: Bool { tokenFlow.isShowingSheet }
    /// "Update Token" was tapped on the sheet: the wizard opens once it's
    /// gone.
    var wantsTokenUpdate: Bool { tokenFlow.wantsTokenUpdate }
    var isShowingTokenUpdate: Bool { tokenFlow.isShowingTokenUpdate }
}

// MARK: - Read-only token flow

/// "This token only reads" → "Update Token" → the account's reconnect
/// wizard, as one state machine shared by every write (CI actions, pull
/// request comments and reviews). Presented by
/// `View.codeReadOnlyTokenFlow(_:…)`.
struct CodeReadOnlyTokenFlow: Equatable {
    private(set) var isShowingSheet = false
    /// "Update Token" was tapped on the sheet: the wizard opens once it's
    /// gone.
    private(set) var wantsTokenUpdate = false
    private(set) var isShowingTokenUpdate = false

    /// The token only reads: the sheet.
    mutating func showSheet() {
        isShowingSheet = true
    }

    /// The sheet's buttons: "Update Token" (`updateToken`) or "Not Now".
    mutating func closeSheet(updateToken: Bool) {
        // SwiftUI also writes `false` through the sheet's binding once a
        // button has closed it: that late call must not undo "Update Token".
        guard isShowingSheet else { return }
        wantsTokenUpdate = updateToken
        isShowingSheet = false
    }

    /// The sheet is gone (any way): the wizard opens when asked.
    mutating func sheetDidDismiss() {
        isShowingSheet = false
        if wantsTokenUpdate {
            wantsTokenUpdate = false
            isShowingTokenUpdate = true
        }
    }

    /// Opens the token wizard directly.
    mutating func updateToken() {
        isShowingTokenUpdate = true
    }

    /// The wizard closed.
    mutating func tokenUpdateDidFinish() {
        isShowingTokenUpdate = false
    }
}

/// The presentation of the CI actions of one screen, around a
/// `CodeCIActionRunner`: `request` (confirmation, or the read-only sheet at
/// once), `confirm` (the call, then the screen's success handler), the
/// "This token only reads" sheet and its "Update Token" (the reconnect
/// wizard of the account; write access is probed again when it closes).
@MainActor
final class CodeCIActionCenter: ObservableObject {

    @Published private(set) var state = CodeCIActionState()

    let runner: CodeCIActionRunner
    let screen: AnalyticsScreen

    private var pending: (action: CodeCIAction, onSuccess: @MainActor (CodePipelineRun?) async -> Void)?
    /// The action in flight (tests await it).
    private(set) var actionTask: Task<Void, Never>?
    private var flagCancellable: AnyCancellable?

    init(runner: CodeCIActionRunner, screen: AnalyticsScreen, flagChanges: AnyPublisher<Void, Never>? = nil) {
        self.runner = runner
        self.screen = screen
        state.isEnabled = runner.isEnabled
        // Remote Config changed `codeBrowsing` / `codeHostCIWrites`: the
        // write buttons appear or disappear on the open screen.
        flagCancellable = (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
    }

    /// Follows a flag change. Turned OFF: the buttons and a pending
    /// confirmation go (an action already sent finishes). Turned ON: the
    /// buttons show and write access is probed.
    func applyFeatureFlags() {
        let isEnabled = runner.isEnabled
        guard isEnabled != state.isEnabled else { return }
        state.isEnabled = isEnabled
        if isEnabled {
            Task { await loadWriteAccess() }
        } else {
            state.confirmation = nil
            pending = nil
        }
    }

    var account: AccountModel { runner.account }
    var host: CodeHostKind { runner.repository.host }

    /// Probes the token once (the buttons don't wait for it).
    func loadWriteAccess() async {
        guard state.isEnabled else { return }
        state.writeAccess = await runner.writeAccess()
    }

    /// A write button was tapped: the read-only sheet when the token is
    /// known to only read, else `confirmation`; `action` runs once confirmed
    /// and `onSuccess` after it worked.
    func request(_ action: CodeCIAction, confirmation: CodeCIConfirmation,
                 onSuccess: @escaping @MainActor (CodePipelineRun?) async -> Void) {
        guard state.isEnabled, !state.isPerforming else { return }
        if runner.isKnownReadOnly || state.writeAccess == .readOnly {
            Log.print.info("[CodeCIActions] Read-only token: sheet before the call")
            state.tokenFlow.showSheet()
            return
        }
        pending = (action, onSuccess)
        state.confirmation = confirmation
    }

    /// The confirmation was dismissed without confirming.
    func cancelConfirmation() {
        state.confirmation = nil
        pending = nil
    }

    /// The confirmation's button: runs the action.
    func confirm() {
        guard let pending, !state.isPerforming else { return }
        state.confirmation = nil
        self.pending = nil
        actionTask = Task { [weak self] in
            await self?.perform(pending.action, onSuccess: pending.onSuccess)
        }
    }

    /// Runs `action` without a confirmation (the run sheet's own button).
    @discardableResult
    func perform(_ action: CodeCIAction, extraParameters: [String: AnalyticsValue] = [:],
                 onSuccess: @MainActor (CodePipelineRun?) async -> Void) async -> CodeCIActionOutcome {
        state.isPerforming = true
        defer { state.isPerforming = false }
        let outcome = await runner.perform(action, screen: screen, extraParameters: extraParameters)
        switch outcome {
        case .succeeded(let run):
            await onSuccess(run)
        case .needsWriteAccess:
            state.writeAccess = .readOnly
            state.tokenFlow.showSheet()
        case .failed(let error):
            state.errorMessage = error.message(host: host)
        }
        return outcome
    }

    /// Shows the read-only sheet (a dispatch learned it).
    func showReadOnlySheet() {
        state.writeAccess = .readOnly
        state.tokenFlow.showSheet()
    }

    /// The sheet's buttons: "Update Token" (`updateToken`) or "Not Now".
    func closeReadOnlySheet(updateToken: Bool) {
        state.tokenFlow.closeSheet(updateToken: updateToken)
    }

    /// The sheet is gone (any way): the wizard opens when asked.
    func readOnlySheetDidDismiss() {
        state.tokenFlow.sheetDidDismiss()
    }

    /// Opens the token wizard directly.
    func updateToken() {
        state.tokenFlow.updateToken()
    }

    /// The wizard closed: write access is probed again (the person retries
    /// the action).
    func tokenUpdateDidFinish() async {
        state.tokenFlow.tokenUpdateDidFinish()
        state.writeAccess = await runner.tokenChanged()
    }

    func dismissError() {
        state.errorMessage = nil
    }

    func showToast(_ text: String) {
        state.toast = ToastMessage(text)
    }

    func dismissToast() {
        state.toast = nil
    }
}
