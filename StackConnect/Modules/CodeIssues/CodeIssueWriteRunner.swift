import Foundation
import StackProtocols

// Issue / work item writes (plan `code-repositories-and-feed.md`, phase 5,
// flag `codeIssues`): create, toggle a task, close, reopen, comment.
// `CodeIssueWriteRunner` performs one write (the read-only check, the call,
// analytics, the 403 → read-only rule), like `CodeDiscoveryWriteRunner`;
// the detail and the New Issue sheet own the presentation (optimistic
// task toggles, the read-only sheet or banner, the error alert).

extension Notification.Name {
    /// An issue was created, edited, closed / reopened or commented on: the
    /// Issues list and the repository home's count read again. `object` is
    /// the repository id.
    static let codeIssuesDidChange = Notification.Name("CodeIssuesDidChange")
}

/// One issue write.
enum CodeIssueWrite: Sendable, Equatable {
    case create
    /// `checked`: the task is checked after it.
    case toggleTask(checked: Bool)
    case close(CodeIssueCloseReason)
    case reopen
    case comment

    var analyticsAction: AnalyticsAction {
        switch self {
        case .create:     return .createIssue
        case .toggleTask: return .toggleIssueTask
        case .close:      return .closeIssue
        case .reopen:     return .reopenIssue
        case .comment:    return .commentIssue
        }
    }

    var analyticsParameters: [String: AnalyticsValue] {
        switch self {
        case .toggleTask(let checked):
            return [AnalyticsParameterKey.enabled: .bool(checked)]
        case .close(let reason):
            return [AnalyticsParameterKey.closeReason: .string(reason == .notPlanned ? "not_planned" : "completed")]
        case .create, .reopen, .comment:
            return [:]
        }
    }
}

/// How an issue write ended.
enum CodeIssueWriteOutcome<Value: Sendable>: Sendable {
    case succeeded(Value)
    /// The token only reads: the "This token only reads" sheet (banner on
    /// New Issue).
    case needsWriteAccess
    case failed(CodeHostError)
}

/// Performs issue writes for one account and repository: refuses at once
/// when the token is known to only read (`CodeHostWriteAccessCache.issues`),
/// sends the call, learns read-only from a 403, tracks the write (`kind`,
/// result, error category).
@MainActor
final class CodeIssueWriteRunner {

    let account: AccountModel
    let repository: CodeRepository

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let accessCache: CodeHostWriteAccessCache
    private let notificationCenter: NotificationCenter
    private var cachedWriter: (any CodeIssueWriting)?

    init(
        account: AccountModel,
        repository: CodeRepository,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.account = account
        self.repository = repository
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.accessCache = accessCache ?? .issues
        self.notificationCenter = notificationCenter
    }

    var host: CodeHostKind { repository.host }

    /// Without a call: a write already answered 403 this session.
    var isKnownReadOnly: Bool {
        accessCache.access(accountId: account.id, repositoryId: repository.id) == .readOnly
    }

    /// The account's writer; `nil` when its credentials are gone.
    func writer() -> (any CodeIssueWriting)? {
        if let cachedWriter { return cachedWriter }
        cachedWriter = providers.makeCapability((any CodeIssueWriting).self, for: account, keychain: keychain)
        return cachedWriter
    }

    /// The token was replaced: forget the read-only mark and the writer.
    func tokenChanged() {
        accessCache.remove(accountId: account.id)
        cachedWriter = nil
    }

    /// Runs `body` with the writer as `write`, on `screen`; a success tells
    /// the list and the home (`codeIssuesDidChange`).
    func perform<Value: Sendable>(
        _ write: CodeIssueWrite,
        screen: AnalyticsScreen,
        _ body: @Sendable (any CodeIssueWriting) async throws -> Value
    ) async -> CodeIssueWriteOutcome<Value> {
        var parameters = write.analyticsParameters
        parameters[AnalyticsParameterKey.kind] = .string(host.providerType.rawValue)
        if isKnownReadOnly {
            track(write, screen: screen, failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            return .needsWriteAccess
        }
        guard let writer = writer() else {
            track(write, screen: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            return .failed(.invalidToken)
        }
        do {
            let value = try await body(writer)
            analytics.track(.action(write.analyticsAction, on: screen, result: .success, parameters: parameters))
            Log.print.info("[CodeIssues] \(write.analyticsAction.rawValue, privacy: .public) done on \(self.host.rawValue, privacy: .public)")
            notificationCenter.post(name: .codeIssuesDidChange, object: repository.id)
            return .succeeded(value)
        } catch {
            let codeHostError = CodeHostError.from(error)
            track(write, screen: screen, failure: codeHostError.analyticsFailure, parameters: parameters)
            Log.print.error("[CodeIssues] \(write.analyticsAction.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                return .needsWriteAccess
            }
            return .failed(codeHostError)
        }
    }

    private func track(_ write: CodeIssueWrite, screen: AnalyticsScreen, failure: AnalyticsFailure,
                       parameters: [String: AnalyticsValue]) {
        analytics.track(.action(write.analyticsAction, on: screen, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }
}
