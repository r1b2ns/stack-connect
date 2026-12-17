import Foundation
import StackProtocols

/// How a settings write ended.
enum CodeRepositorySettingsOutcome<Value: Sendable>: Sendable {
    case succeeded(Value)
    /// The token only reads: the read-only banner (remembered for the
    /// session in `CodeHostWriteAccessCache.settings`).
    case needsWriteAccess
    /// The person's role can't: the "Only admins" banner.
    case notAdmin
    /// Anything else: the alert's message.
    case failed(message: String)
}

/// One settings write, for analytics.
enum CodeRepositorySettingsWrite: Sendable {
    case change(CodeRepositorySettingChange)
    case saveBranchRules
    case removeBranchRules

    var action: AnalyticsAction {
        switch self {
        case .change:            return .changeRepositorySetting
        case .saveBranchRules:   return .saveBranchProtection
        case .removeBranchRules: return .removeBranchProtection
        }
    }
}

/// Performs repository settings writes for one account and repository:
/// refuses at once when the token is known to only read, sends the call,
/// learns read-only (`missingScope`) and not-admin (`notAdmin`) from the
/// answer, tracks the write (`kind`, `setting`, result, error category).
/// Shared by the settings screen and its sheets.
@MainActor
final class CodeRepositorySettingsRunner {

    let account: AccountModel
    private(set) var repository: CodeRepository

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let accessCache: CodeHostWriteAccessCache

    init(
        account: AccountModel,
        repository: CodeRepository,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        self.account = account
        self.repository = repository
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.accessCache = accessCache ?? .settings
    }

    var host: CodeHostKind { repository.host }

    /// Without a call: a write already answered 403 for the token this
    /// session.
    var isKnownReadOnly: Bool {
        accessCache.access(accountId: account.id, repositoryId: repository.id) == .readOnly
    }

    /// The account's settings side; `nil` when its credentials are gone.
    func manager() -> (any CodeRepositorySettingsManaging)? {
        providers.makeCapability((any CodeRepositorySettingsManaging).self, for: account, keychain: keychain)
    }

    /// The account's browser (branches for the pickers).
    func browser() -> (any CodeHostBrowsing)? {
        providers.makeBrowser(for: account, keychain: keychain)
    }

    /// A rename moved the repository: later calls use the new path (GitHub
    /// addresses repositories by path).
    func repositoryRenamed(to name: String) {
        guard host == .github else { return }
        let owner = repository.namespace
        repository = CodeRepository(host: repository.host, externalId: repository.externalId,
                                    fullPath: owner.isEmpty ? name : "\(owner)/\(name)", name: name,
                                    defaultBranch: repository.defaultBranch, webURL: repository.webURL.map { url in
                                        url.deletingLastPathComponent().appendingPathComponent(name)
                                    }, visibility: repository.visibility, lastActivityAt: repository.lastActivityAt,
                                    summary: repository.summary)
    }

    /// The token was replaced: forget the read-only mark.
    func tokenChanged() {
        accessCache.remove(accountId: account.id)
    }

    func perform<Value: Sendable>(
        _ write: CodeRepositorySettingsWrite,
        screen: AnalyticsScreen,
        _ body: @Sendable (any CodeRepositorySettingsManaging, CodeRepository) async throws -> Value
    ) async -> CodeRepositorySettingsOutcome<Value> {
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(host.providerType.rawValue)]
        if case .change(let change) = write {
            parameters[AnalyticsParameterKey.setting] = .string(change.analyticsName)
        }
        if isKnownReadOnly {
            track(write, screen: screen, failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            return .needsWriteAccess
        }
        guard let manager = manager() else {
            track(write, screen: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            return .failed(message: CodeHostError.invalidToken.message(host: host))
        }
        let repository = self.repository
        do {
            let value = try await body(manager, repository)
            analytics.track(.action(write.action, on: screen, result: .success, parameters: parameters))
            Log.print.info("[RepositorySettings] \(write.action.rawValue, privacy: .public) done on \(self.host.rawValue, privacy: .public)")
            return .succeeded(value)
        } catch let error as CodeRepositorySettingsError {
            let category: AnalyticsErrorCategory = error == .notAdmin ? .forbidden : .unknown
            track(write, screen: screen, failure: AnalyticsFailure(category: category, errorCode: error.category), parameters: parameters)
            Log.print.error("[RepositorySettings] \(write.action.rawValue, privacy: .public) refused: \(error.category, privacy: .public)")
            if error == .notAdmin { return .notAdmin }
            return .failed(message: CodeRepositorySettingsCopy.errorMessage(error, host: host))
        } catch {
            let codeHostError = CodeHostError.from(error)
            track(write, screen: screen, failure: codeHostError.analyticsFailure, parameters: parameters)
            Log.print.error("[RepositorySettings] \(write.action.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                return .needsWriteAccess
            }
            return .failed(message: CodeRepositorySettingsCopy.errorMessage(codeHostError, host: host))
        }
    }

    private func track(_ write: CodeRepositorySettingsWrite, screen: AnalyticsScreen, failure: AnalyticsFailure,
                       parameters: [String: AnalyticsValue]) {
        analytics.track(.action(write.action, on: screen, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }
}
