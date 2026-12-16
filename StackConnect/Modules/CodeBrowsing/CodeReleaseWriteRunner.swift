import Foundation
import StackProtocols

// Tag and release writes (Code › Tags / Releases "+"). `CodeReleaseWriteRunner`
// performs one write (the read-only check, the call, analytics, the 403 →
// read-only rule), like `CodeIssueWriteRunner`; New Tag and New Release own
// the presentation (the read-only banner, the rule warning, the error
// alert).

extension Notification.Name {
    /// A tag or a release was created: the Tags and Releases lists and the
    /// repository home read again. `object` is the repository id.
    static let codeReleasesDidChange = Notification.Name("CodeReleasesDidChange")
}

/// One tag or release write.
enum CodeReleaseWrite: Sendable, Equatable {
    case createTag(annotated: Bool)
    /// `mode`: `draft`, `prerelease`, `scheduled` or `published`.
    case createRelease(mode: String)
    case generateNotes

    var analyticsAction: AnalyticsAction {
        switch self {
        case .createTag:     return .createTag
        case .createRelease: return .createRelease
        case .generateNotes: return .generateReleaseNotes
        }
    }

    var analyticsParameters: [String: AnalyticsValue] {
        switch self {
        case .createTag(let annotated):
            return [AnalyticsParameterKey.mode: .string(annotated ? "annotated" : "lightweight")]
        case .createRelease(let mode):
            return [AnalyticsParameterKey.mode: .string(mode)]
        case .generateNotes:
            return [:]
        }
    }

    /// Whether a success changes the lists.
    var changesRepository: Bool { self != .generateNotes }
}

/// Why a tag or release write failed.
enum CodeReleaseWriteFailure: Equatable, Sendable {
    /// A rule, a taken name or another refusal (`CodeRefWriteError`).
    case refused(CodeRefWriteError)
    case host(CodeHostError)

    var category: String {
        switch self {
        case .refused(let error): return error.category
        case .host(let error):    return error.category
        }
    }

    /// The alert's message for `host` (a rule is shown inline instead).
    func message(host: CodeHostKind) -> String {
        switch self {
        case .refused(.alreadyExists):
            return CodeReleaseCreationCopy.alreadyExists
        case .refused(.blocked):
            return CodeReleaseCreationCopy.blockedMessage(host)
        case .refused(.rejected(let hostMessage)):
            return CodeReleaseCreationCopy.rejected(host, hostMessage: hostMessage)
        case .host(let error):
            return error.message(host: host)
        }
    }

    var isBlocked: Bool {
        if case .refused(.blocked) = self { return true }
        return false
    }
}

/// How a tag or release write ended.
enum CodeReleaseWriteOutcome<Value: Sendable>: Sendable {
    case succeeded(Value)
    /// The token only reads: the "This token only reads" banner.
    case needsWriteAccess
    case failed(CodeReleaseWriteFailure)
}

/// Performs tag and release writes for one account and repository: refuses
/// at once when the token is known to only read
/// (`CodeHostWriteAccessCache.releases`), sends the call, learns read-only
/// from a 403, tracks the write (`kind`, `mode`, result, error category).
@MainActor
final class CodeReleaseWriteRunner {

    let account: AccountModel
    let repository: CodeRepository

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let accessCache: CodeHostWriteAccessCache
    private let notificationCenter: NotificationCenter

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
        self.accessCache = accessCache ?? .releases
        self.notificationCenter = notificationCenter
    }

    var host: CodeHostKind { repository.host }

    /// Without a call: a write already answered 403 this session.
    var isKnownReadOnly: Bool {
        accessCache.access(accountId: account.id, repositoryId: repository.id) == .readOnly
    }

    /// The account's provider as `type`; `nil` when its credentials are gone
    /// or its host can't (`CodeReleaseCreating` on Azure DevOps).
    func capability<Capability>(_ type: Capability.Type) -> Capability? {
        providers.makeCapability(type, for: account, keychain: keychain)
    }

    /// The account's browser (branches, tags, commits).
    func browser() -> (any CodeHostBrowsing)? {
        providers.makeBrowser(for: account, keychain: keychain)
    }

    /// The token was replaced: forget the read-only mark.
    func tokenChanged() {
        accessCache.remove(accountId: account.id)
    }

    /// Runs `body` with the account's `Writer` as `write`, on `screen`; a
    /// created tag or release tells the lists (`codeReleasesDidChange`).
    func perform<Writer: Sendable, Value: Sendable>(
        _ write: CodeReleaseWrite,
        as writerType: Writer.Type,
        screen: AnalyticsScreen,
        _ body: @Sendable (Writer) async throws -> Value
    ) async -> CodeReleaseWriteOutcome<Value> {
        var parameters = write.analyticsParameters
        parameters[AnalyticsParameterKey.kind] = .string(host.providerType.rawValue)
        if isKnownReadOnly {
            track(write, screen: screen, failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            return .needsWriteAccess
        }
        guard let writer = capability(writerType) else {
            track(write, screen: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            return .failed(.host(.invalidToken))
        }
        do {
            let value = try await body(writer)
            analytics.track(.action(write.analyticsAction, on: screen, result: .success, parameters: parameters))
            Log.print.info("[CodeReleases] \(write.analyticsAction.rawValue, privacy: .public) done on \(self.host.rawValue, privacy: .public)")
            if write.changesRepository {
                notificationCenter.post(name: .codeReleasesDidChange, object: repository.id)
            }
            return .succeeded(value)
        } catch let error as CodeRefWriteError {
            track(write, screen: screen, failure: AnalyticsFailure(category: .forbidden, errorCode: error.category), parameters: parameters)
            Log.print.error("[CodeReleases] \(write.analyticsAction.rawValue, privacy: .public) refused: \(error.category, privacy: .public)")
            return .failed(.refused(error))
        } catch {
            let codeHostError = CodeHostError.from(error)
            track(write, screen: screen, failure: codeHostError.analyticsFailure, parameters: parameters)
            Log.print.error("[CodeReleases] \(write.analyticsAction.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                return .needsWriteAccess
            }
            return .failed(.host(codeHostError))
        }
    }

    private func track(_ write: CodeReleaseWrite, screen: AnalyticsScreen, failure: AnalyticsFailure,
                       parameters: [String: AnalyticsValue]) {
        analytics.track(.action(write.analyticsAction, on: screen, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }
}
