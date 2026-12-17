import XCTest
import StackProtocols
@testable import StackConnect

// MARK: - Mocks

/// A provider whose repository settings are scripted: the settings read,
/// the error of the next writes, the branch rules. Records every change and
/// rules save. Its `CodeHostProviding` part answers empty.
final class MockRepositorySettingsManager: CodeHostProviding, CodeRepositorySettingsManaging, @unchecked Sendable {

    let host: CodeHostKind
    var settingsResult: Result<CodeRepositorySettings, Error>
    /// Thrown by every `apply` while set.
    var applyError: Error?
    /// Thrown by every `saveBranchRules` / `removeBranchRules` while set.
    var rulesError: Error?
    /// `branchRules(for:)` answers, by branch; missing ⇒ `nil`.
    var rules: [String: CodeBranchRules] = [:]
    /// Thrown by `branchRules(for:)` while set.
    var readRulesError: Error?
    /// Runs inside `apply` and `saveBranchRules`, before they answer (to see
    /// the screen mid-save).
    var onWrite: (@Sendable () async -> Void)?

    private let lock = NSLock()
    private var _changes: [CodeRepositorySettingChange] = []
    private var _savedRules: [CodeBranchRules] = []
    private var _removedRules: [String] = []
    private var _rulesReads: [String] = []

    var changes: [CodeRepositorySettingChange] { lock.withLock { _changes } }
    var savedRules: [CodeBranchRules] { lock.withLock { _savedRules } }
    var removedRules: [String] { lock.withLock { _removedRules } }
    var rulesReads: [String] { lock.withLock { _rulesReads } }

    init(host: CodeHostKind, settings: CodeRepositorySettings) {
        self.host = host
        self.settingsResult = .success(settings)
    }

    func repositorySettings(of repository: CodeRepository) async throws -> CodeRepositorySettings {
        try settingsResult.get()
    }

    func apply(_ change: CodeRepositorySettingChange, to repository: CodeRepository) async throws {
        lock.withLock { _changes.append(change) }
        await onWrite?()
        if let applyError { throw applyError }
    }

    func branchRules(for branch: String, in repository: CodeRepository) async throws -> CodeBranchRules? {
        lock.withLock { _rulesReads.append(branch) }
        if let readRulesError { throw readRulesError }
        return rules[branch]
    }

    func saveBranchRules(_ rules: CodeBranchRules, in repository: CodeRepository) async throws -> CodeBranchRules {
        lock.withLock { _savedRules.append(rules) }
        await onWrite?()
        if let rulesError { throw rulesError }
        return rules
    }

    func removeBranchRules(for branch: String, in repository: CodeRepository) async throws {
        lock.withLock { _removedRules.append(branch) }
        if let rulesError { throw rulesError }
    }

    // MARK: CodeHostProviding (unused)

    func currentUser() async throws -> CodeHostUser { CodeHostUser(login: "octocat", displayName: "The Octocat") }
    func repositories() async throws -> [CodeRepository] { [] }
    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? { nil }
    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] { [] }
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount { .page(count: 0) }
    func tags(in repository: CodeRepository) async throws -> [CodeTag] { [] }
    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] { [] }
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] { [] }
    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? { nil }
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] { [] }
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? { nil }
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] { [] }
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] { [] }
}

/// Hands out `manager` as the provider and `browser` for any credentials.
final class MockRepositorySettingsProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let manager: MockRepositorySettingsManager
    let browser: MockCodeHostBrowser

    init(manager: MockRepositorySettingsManager, browser: MockCodeHostBrowser) {
        self.manager = manager
        self.browser = browser
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        manager
    }

    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)? {
        browser
    }
}

// MARK: - Tests

/// Repository Settings: loading, the optimistic save of toggles and pickers
/// (restored on failure, "Try Again"), the sheets' saves, the merge method
/// guard, the read-only token and no-admin states, archive, and Azure
/// DevOps' branch policies.
@MainActor
final class CodeRepositorySettingsViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var accessCache: CodeHostWriteAccessCache!
    private var browser: MockCodeHostBrowser!

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        accessCache = CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
        browser = MockCodeHostBrowser()
        browser.branchesResult = .success([CodeBrowsingFixtures.branch("main", isDefault: true),
                                           CodeBrowsingFixtures.branch("develop")])
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        accessCache = nil
        browser = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func account(_ host: CodeHostKind) -> AccountModel {
        let provider: ProviderType
        switch host {
        case .github:      provider = .github
        case .gitlab:      provider = .gitlab
        case .azureDevOps: provider = .azureDevOps
        }
        let account = CodeHostFixtures.account(provider, id: "acc-\(host.rawValue)")
        CodeHostCredentials(host: host, token: "t", organization: host == .azureDevOps ? "org" : nil)
            .save(accountId: account.id, keychain: keychain)
        return account
    }

    private func repository(_ host: CodeHostKind) -> CodeRepository {
        CodeHostFixtures.repository(host, path: "octocat/hello", id: "1", branch: "main")
    }

    static func gitHubSettings(access: CodeRepositorySettingsAccess = .canEdit, isArchived: Bool = false) -> CodeRepositorySettings {
        CodeRepositorySettings(
            host: .github, name: "hello", description: "Hi", homepage: "https://example.com", topics: ["ios"], defaultBranch: "main",
            visibility: .public, isArchived: isArchived, roleName: access == .notAdmin ? "Write" : "Admin", access: access,
            flags: [.wiki: false, .issues: true, .autoMerge: true],
            github: GitHubRepositorySettings(merge: GitHubMergeOptions(), isOrganizationOwned: false, activeRulesets: 1,
                                             defaultBranchProtection: nil)
        )
    }

    static func azureSettings(access: CodeRepositorySettingsAccess = .canEdit,
                              denied: Set<CodeRepositorySettingsPermission> = []) -> CodeRepositorySettings {
        CodeRepositorySettings(host: .azureDevOps, name: "hello", defaultBranch: "main", access: access, deniedPermissions: denied,
                               flags: [.caseEnforcement: false], azure: AzureRepositorySettings(policies: [], maximumFileSize: nil))
    }

    private func make(_ manager: MockRepositorySettingsManager) -> CodeRepositorySettingsViewModel {
        CodeRepositorySettingsViewModel(repository: repository(manager.host), account: account(manager.host), keychain: keychain,
                                        analytics: analytics,
                                        providers: MockRepositorySettingsProviderFactory(manager: manager, browser: browser),
                                        accessCache: accessCache)
    }

    private func loaded(_ manager: MockRepositorySettingsManager) async -> CodeRepositorySettingsViewModel {
        let viewModel = make(manager)
        await viewModel.load()
        return viewModel
    }

    private func actions(_ name: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.parameters[AnalyticsParameterKey.actionName] == .string(name.rawValue) }
    }

    // MARK: - Load

    func testLoadShowsTheSettingsAndAllowsEditing() async {
        let viewModel = await loaded(MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings()))

        XCTAssertTrue(viewModel.uiState.hasLoaded)
        XCTAssertEqual(viewModel.uiState.settings?.name, "hello")
        XCTAssertEqual(viewModel.uiState.rowMode, .edit)
        XCTAssertFalse(viewModel.uiState.showsReadOnlyBanner)
        XCTAssertFalse(viewModel.uiState.showsNotAdminBanner)
        XCTAssertNil(viewModel.uiState.loadError)
    }

    func testALoadErrorShowsItsMessage() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.settingsResult = .failure(CodeHostError.notFound)

        let viewModel = await loaded(manager)

        XCTAssertNil(viewModel.uiState.settings)
        XCTAssertNotNil(viewModel.uiState.loadError)
        XCTAssertTrue(viewModel.uiState.hasLoaded)
    }

    func testWithoutCredentialsTheLoadFails() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        let account = CodeHostFixtures.account(.github, id: "no-credentials")
        let viewModel = CodeRepositorySettingsViewModel(repository: repository(.github), account: account, keychain: keychain,
                                                        analytics: analytics,
                                                        providers: MockRepositorySettingsProviderFactory(manager: manager, browser: browser),
                                                        accessCache: accessCache)

        await viewModel.load()

        XCTAssertEqual(viewModel.uiState.loadError, CodeBrowsingCopy.noCredentials)
    }

    // MARK: - Optimistic save

    func testAToggleShowsTheNewValueWhileSavingThenTheToast() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        let viewModel = await loaded(manager)
        let seen = SettingsTestBox<(Bool?, Bool)>((nil, false))
        manager.onWrite = { @MainActor in
            seen.value = (viewModel.uiState.settings?.flags[.wiki], viewModel.uiState.isSaving("wiki"))
        }

        await viewModel.change(.flag(.wiki, true))

        XCTAssertEqual(seen.value.0, true, "the new value shows before the host answers")
        XCTAssertTrue(seen.value.1, "the row shows Saving… while the host saves")
        XCTAssertEqual(manager.changes, [.flag(.wiki, true)])
        XCTAssertEqual(viewModel.uiState.settings?.flags[.wiki], true)
        XCTAssertFalse(viewModel.uiState.isSaving("wiki"))
        XCTAssertEqual(viewModel.uiState.saveState("wiki"), .idle)
        XCTAssertEqual(viewModel.toastMessage?.text, CodeRepositorySettingsCopy.saved(.github))
        let tracked = actions(.changeRepositorySetting)
        XCTAssertEqual(tracked.count, 1)
        XCTAssertEqual(tracked.first?.parameters[AnalyticsParameterKey.setting], .string("wiki"))
        XCTAssertEqual(tracked.first?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testARefusedToggleRestoresTheValueAndOffersTryAgain() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeRepositorySettingsError.rejected(hostMessage: "nope")
        let viewModel = await loaded(manager)

        await viewModel.change(.flag(.wiki, true))

        XCTAssertEqual(viewModel.uiState.settings?.flags[.wiki], false, "the old value is back")
        XCTAssertEqual(viewModel.uiState.saveState("wiki"), .failed(CodeRepositorySettingsCopy.notSaved))
        XCTAssertEqual(viewModel.uiState.errorMessage,
                       CodeRepositorySettingsCopy.errorMessage(CodeRepositorySettingsError.rejected(hostMessage: "nope"), host: .github))
        XCTAssertEqual(viewModel.uiState.failedChange, .change(.flag(.wiki, true)))
        XCTAssertNil(viewModel.toastMessage)
        XCTAssertEqual(actions(.changeRepositorySetting).first?.parameters[AnalyticsParameterKey.result], .string("failure"))

        manager.applyError = nil
        await viewModel.retry()

        XCTAssertEqual(manager.changes, [.flag(.wiki, true), .flag(.wiki, true)])
        XCTAssertEqual(viewModel.uiState.settings?.flags[.wiki], true)
        XCTAssertEqual(viewModel.uiState.saveState("wiki"), .idle)
        XCTAssertNil(viewModel.uiState.errorMessage)
        XCTAssertNil(viewModel.uiState.failedChange)
    }

    func testDismissingTheErrorKeepsTheRestoredValue() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeHostError.server(statusCode: 500)
        let viewModel = await loaded(manager)
        await viewModel.change(.flag(.autoMerge, false))

        viewModel.dismissError()

        XCTAssertNil(viewModel.uiState.errorMessage)
        XCTAssertNil(viewModel.uiState.failedChange)
        XCTAssertEqual(viewModel.uiState.settings?.flags[.autoMerge], true)
        XCTAssertTrue(viewModel.uiState.hasFailed("auto_merge"), "the row keeps saying it didn't save")
    }

    func testAGitLabPickerRestoresItsLevelOnFailure() async {
        let settings = CodeRepositorySettings(
            host: .gitlab, name: "hello", topics: [], defaultBranch: "main", roleName: "Maintainer",
            gitlab: GitLabRepositorySettings(features: [.wiki: .enabled], mergeMethod: .merge, squashOption: .defaultOff,
                                             protectedBranches: [], approvals: .premiumOnly, accessLevel: GitLabRole.maintainer))
        let manager = MockRepositorySettingsManager(host: .gitlab, settings: settings)
        manager.applyError = CodeRepositorySettingsError.notApplied
        let viewModel = await loaded(manager)

        await viewModel.change(.gitLabAccess(.wiki, .private))

        XCTAssertEqual(viewModel.uiState.settings?.gitlab?.features[.wiki], .enabled)
        XCTAssertTrue(viewModel.uiState.hasFailed("access_wiki"))
    }

    // MARK: - Read-only token and no admin

    func testA403ForTheTokenShowsTheReadOnlyBannerAndLocksTheControls() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeHostError.missingScope
        let viewModel = await loaded(manager)

        await viewModel.change(.flag(.wiki, true))

        XCTAssertEqual(viewModel.uiState.settings?.flags[.wiki], false)
        XCTAssertTrue(viewModel.uiState.showsReadOnlyBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .locked)
        XCTAssertNil(viewModel.uiState.errorMessage, "the banner explains it, no alert")
        XCTAssertFalse(viewModel.uiState.hasFailed("wiki"))

        await viewModel.change(.flag(.issues, false))
        XCTAssertEqual(manager.changes.count, 1, "a locked screen sends nothing")
    }

    func testAReadOnlyTokenIsRememberedForTheNextVisit() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeHostError.missingScope
        let first = await loaded(manager)
        await first.change(.flag(.wiki, true))

        let second = make(manager)

        XCTAssertTrue(second.uiState.showsReadOnlyBanner, "known before any call")
    }

    func testReadAsReadOnlyLocksWithoutTheValuesAsText() async {
        let viewModel = await loaded(MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings(access: .readOnlyToken)))

        XCTAssertTrue(viewModel.uiState.showsReadOnlyBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .locked)
        XCTAssertFalse(viewModel.uiState.showsValuesAsText)
        let result = await viewModel.save(.name("other"))
        XCTAssertEqual(result, .blocked)
    }

    func testWithoutTheAdminRoleTheValuesShowAsText() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings(access: .notAdmin))
        let viewModel = await loaded(manager)

        XCTAssertTrue(viewModel.uiState.showsNotAdminBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .text)
        XCTAssertFalse(viewModel.uiState.canToggleArchive)

        await viewModel.change(.flag(.wiki, true))
        XCTAssertTrue(manager.changes.isEmpty)
    }

    func testANotAdminRefusalSwitchesToTheNoAdminState() async {
        let manager = MockRepositorySettingsManager(host: .gitlab, settings: Self.gitHubSettings())
        manager.applyError = CodeRepositorySettingsError.notAdmin
        let viewModel = await loaded(manager)

        await viewModel.change(.flag(.wiki, true))

        XCTAssertEqual(viewModel.uiState.settings?.flags[.wiki], false)
        XCTAssertTrue(viewModel.uiState.showsNotAdminBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .text)
        XCTAssertNil(viewModel.uiState.errorMessage)
    }

    func testANewTokenReadsAgainAndForgetsTheReadOnlyMark() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeHostError.missingScope
        let viewModel = await loaded(manager)
        await viewModel.change(.flag(.wiki, true))
        XCTAssertTrue(viewModel.uiState.showsReadOnlyBanner)

        viewModel.updateToken()
        XCTAssertTrue(viewModel.uiState.tokenFlow.isShowingTokenUpdate)
        viewModel.tokenUpdateDidFinish()

        XCTAssertFalse(viewModel.uiState.tokenFlow.isShowingTokenUpdate)
        XCTAssertFalse(viewModel.uiState.showsReadOnlyBanner)
        XCTAssertFalse(viewModel.runner.isKnownReadOnly)
    }

    // MARK: - Sheets

    func testASheetSaveAppliesTheValueOnlyOnceTheHostAccepts() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        let viewModel = await loaded(manager)
        let seen = SettingsTestBox<String?>(nil)
        manager.onWrite = { @MainActor in seen.value = viewModel.uiState.settings?.description }

        let result = await viewModel.save(.description("New"))

        XCTAssertEqual(result, .saved)
        XCTAssertEqual(seen.value, "Hi", "not optimistic")
        XCTAssertEqual(viewModel.uiState.settings?.description, "New")
        XCTAssertEqual(viewModel.toastMessage?.text, CodeRepositorySettingsCopy.saved(.github))
    }

    func testARefusedSheetSaveKeepsTheOldValueAndReturnsTheMessage() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeRepositorySettingsError.rejected(hostMessage: nil)
        let viewModel = await loaded(manager)

        let result = await viewModel.save(.topics(["a", "b"]))

        XCTAssertEqual(result, .failed(CodeRepositorySettingsCopy.errorMessage(CodeRepositorySettingsError.rejected(hostMessage: nil),
                                                                               host: .github)))
        XCTAssertEqual(viewModel.uiState.settings?.topics, ["ios"])
        XCTAssertNil(viewModel.uiState.errorMessage, "the sheet shows it")
    }

    func testRenamingOnGitHubMovesTheRepositoryPath() async {
        let viewModel = await loaded(MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings()))

        let result = await viewModel.save(.name("world"))

        XCTAssertEqual(result, .saved)
        XCTAssertEqual(viewModel.uiState.settings?.name, "world")
        XCTAssertEqual(viewModel.uiState.repository.fullPath, "octocat/world")
        XCTAssertEqual(viewModel.runner.repository.name, "world")
    }

    // MARK: - Merge methods guard

    func testTheLastMergeMethodCantBeTurnedOff() {
        var options = GitHubMergeOptions(allowMergeCommit: false, allowSquashMerge: true, allowRebaseMerge: false)

        XCTAssertFalse(options.set(.squash, allowed: false))
        XCTAssertTrue(options.allowSquashMerge, "nothing changed")
        XCTAssertTrue(options.set(.rebase, allowed: true))
        XCTAssertTrue(options.set(.squash, allowed: false))
        XCTAssertEqual(options.allowedMethods, [.rebase])
    }

    func testSavingNoMergeMethodIsRefusedWithoutACall() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        let viewModel = await loaded(manager)
        let none = GitHubMergeOptions(allowMergeCommit: false, allowSquashMerge: false, allowRebaseMerge: false)

        let result = await viewModel.save(.gitHubMerge(none))
        await viewModel.change(.gitHubMerge(none))

        XCTAssertEqual(result, .failed(CodeRepositorySettingsCopy.atLeastOneMethod))
        XCTAssertTrue(manager.changes.isEmpty)
        XCTAssertEqual(viewModel.uiState.settings?.github?.merge, GitHubMergeOptions())
    }

    func testMergeOptionsSaveNormalizedWording() {
        var options = GitHubMergeOptions()
        options.squashTitle = .commitOrPullRequestTitle
        options.squashMessage = .blank
        options.mergeTitle = .pullRequestTitle
        options.mergeMessage = .pullRequestTitle

        let normalized = options.normalized()

        XCTAssertEqual(normalized.squashMessage, .commitMessages)
        XCTAssertEqual(normalized.mergeMessage, .pullRequestBody)
    }

    // MARK: - Archive

    func testAnArchivedRepositoryLocksEverythingButUnarchive() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings(isArchived: true))
        let viewModel = await loaded(manager)

        XCTAssertEqual(viewModel.uiState.rowMode, .locked)
        XCTAssertTrue(viewModel.uiState.canToggleArchive)
        await viewModel.change(.flag(.wiki, true))
        let blocked = await viewModel.save(.description("x"))
        XCTAssertEqual(blocked, .blocked)
        XCTAssertTrue(manager.changes.isEmpty)

        await viewModel.toggleArchive()

        XCTAssertEqual(manager.changes, [.archived(false)])
        XCTAssertFalse(viewModel.uiState.isArchived)
        XCTAssertEqual(viewModel.uiState.rowMode, .edit)
    }

    func testARefusedArchiveShowsTheAlertWithTryAgain() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings())
        manager.applyError = CodeHostError.server(statusCode: 500)
        let viewModel = await loaded(manager)

        await viewModel.toggleArchive()

        XCTAssertFalse(viewModel.uiState.isArchived)
        XCTAssertNotNil(viewModel.uiState.errorMessage)
        XCTAssertEqual(viewModel.uiState.failedChange, .change(.archived(true)))
    }

    func testGitLabArchiveNeedsOwner() async {
        var settings = Self.gitHubSettings()
        settings.canArchive = false
        let viewModel = await loaded(MockRepositorySettingsManager(host: .gitlab, settings: settings))

        XCTAssertFalse(viewModel.uiState.canToggleArchive)
    }

    // MARK: - Azure DevOps policies

    // MARK: - Access checked up front

    func testGitHubNoAdminShowsTheTipOnLoadWithoutAnyAction() async {
        let manager = MockRepositorySettingsManager(host: .github, settings: Self.gitHubSettings(access: .notAdmin))
        let viewModel = await loaded(manager)

        XCTAssertTrue(viewModel.uiState.showsNotAdminBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .text)
        XCTAssertTrue(manager.changes.isEmpty, "No write was needed to learn it")
    }

    func testAReadOnlyTokenReadUpFrontShowsTheTokenTipOnLoad() async {
        let manager = MockRepositorySettingsManager(host: .gitlab, settings: Self.gitHubSettings(access: .readOnlyToken))
        let viewModel = await loaded(manager)

        XCTAssertTrue(viewModel.uiState.showsReadOnlyBanner)
        XCTAssertFalse(viewModel.uiState.showsNotAdminBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .locked)
    }

    func testAzureWithoutEditPoliciesShowsTheTipOnLoadAndLocksOnlyThoseRows() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings(denied: [.editPolicies]))
        manager.rules = ["main": .azure(azurePolicies("main", reviewers: false))]
        let viewModel = await loaded(manager)
        let state = viewModel.uiState

        XCTAssertTrue(state.showsNotAdminBanner)
        XCTAssertFalse(state.showsReadOnlyBanner)
        XCTAssertEqual(state.deniedPermissions, [.editPolicies])
        XCTAssertEqual(state.rowMode, .edit, "The rest stays editable")
        XCTAssertEqual(state.rowMode(needing: .editPolicies), .text)
        XCTAssertEqual(state.rowMode(needing: .rename), .edit)
        XCTAssertTrue(state.canToggleArchive)

        await viewModel.change(.flag(.caseEnforcement, true))
        await viewModel.changePolicies(azurePolicies("main", reviewers: true), key: CodeRepositorySettingsRowKey.azureMinimumReviewers)
        let defaultBranch = await viewModel.save(.defaultBranch("develop"))
        let mergeTypes = await viewModel.savePolicies(azurePolicies("main", reviewers: true))
        XCTAssertEqual(defaultBranch, .blocked)
        XCTAssertEqual(mergeTypes, .blocked)
        XCTAssertTrue(manager.changes.isEmpty)
        XCTAssertTrue(manager.savedRules.isEmpty)

        let renamed = await viewModel.save(.name("renamed"))
        XCTAssertEqual(renamed, .saved, "A permission the person has still saves")
    }

    func testAzureWithoutDisableLocksOnlyTheDangerZone() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings(denied: [.disable]))
        let viewModel = await loaded(manager)

        XCTAssertTrue(viewModel.uiState.showsNotAdminBanner)
        XCTAssertFalse(viewModel.uiState.canToggleArchive)
        await viewModel.toggleArchive()
        XCTAssertTrue(manager.changes.isEmpty)
    }

    func testAzureWithoutAnyPermissionIsTheNoAdminState() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps,
                                                    settings: Self.azureSettings(access: .notAdmin, denied: Set(CodeRepositorySettingsPermission.allCases)))
        let viewModel = await loaded(manager)

        XCTAssertTrue(viewModel.uiState.showsNotAdminBanner)
        XCTAssertEqual(viewModel.uiState.rowMode, .text)
        XCTAssertEqual(viewModel.uiState.deniedPermissions, [], "The whole screen is locked: no per-row list")
    }

    func testAzureUnknownPermissionsKeepEditingAndARefusalStillShowsTheTip() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings())
        manager.applyError = CodeRepositorySettingsError.notAdmin
        let viewModel = await loaded(manager)
        XCTAssertFalse(viewModel.uiState.showsNotAdminBanner)

        _ = await viewModel.save(.name("renamed"))

        XCTAssertTrue(viewModel.uiState.showsNotAdminBanner, "The reactive fallback still flips to the tip")
        XCTAssertEqual(viewModel.uiState.rowMode, .text)
    }

    func testAGitHubPlanLimitKeepsTheScreenEditableWithoutBanners() async {
        var settings = Self.gitHubSettings()
        settings.github?.protectionNeedsPaidPlan = true
        let manager = MockRepositorySettingsManager(host: .github, settings: settings)
        let viewModel = await loaded(manager)

        XCTAssertEqual(viewModel.uiState.settings?.github?.protectionNeedsPaidPlan, true)
        XCTAssertFalse(viewModel.uiState.showsNotAdminBanner, "A plan limit isn't a role")
        XCTAssertFalse(viewModel.uiState.showsReadOnlyBanner, "nor the token")
        XCTAssertEqual(viewModel.uiState.rowMode, .edit)
        await viewModel.change(.flag(.wiki, true))
        XCTAssertEqual(manager.changes, [.flag(.wiki, true)], "The rest still saves")
    }

    func testThePartialBannerNamesWhatIsMissing() {
        let message = CodeRepositorySettingsCopy.notAdminPartialMessage([.editPolicies, .rename])
        XCTAssertTrue(message.contains(CodeRepositorySettingsCopy.permissionAction(.rename)))
        XCTAssertTrue(message.contains(CodeRepositorySettingsCopy.permissionAction(.editPolicies)))
        XCTAssertFalse(message.contains(CodeRepositorySettingsCopy.permissionAction(.disable)))
    }

    private func azurePolicies(_ branch: String, reviewers: Bool) -> AzureBranchPolicies {
        var policies = AzureBranchPolicies(branch: branch)
        policies.requireMinimumReviewers = reviewers
        return policies
    }

    func testAzureLoadsTheDefaultBranchPolicies() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings())
        manager.rules = ["main": .azure(azurePolicies("main", reviewers: true))]

        let viewModel = await loaded(manager)

        XCTAssertEqual(viewModel.uiState.policyBranch, "main")
        XCTAssertEqual(viewModel.uiState.azurePolicies?.requireMinimumReviewers, true)
        XCTAssertEqual(viewModel.uiState.policyBranchOptions, ["main", "develop"])
    }

    func testAzurePickingABranchReadsItsPolicies() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings())
        manager.rules = ["main": .azure(azurePolicies("main", reviewers: true)),
                         "develop": .azure(azurePolicies("develop", reviewers: false))]
        let viewModel = await loaded(manager)

        await viewModel.selectPolicyBranch("develop")

        XCTAssertEqual(manager.rulesReads, ["main", "develop"])
        XCTAssertEqual(viewModel.uiState.azurePolicies?.branch, "develop")
        XCTAssertEqual(viewModel.uiState.azurePolicies?.requireMinimumReviewers, false)
    }

    func testAzureAPolicyToggleSavesAndRestoresOnFailure() async {
        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings())
        manager.rules = ["main": .azure(azurePolicies("main", reviewers: false))]
        let viewModel = await loaded(manager)
        let key = CodeRepositorySettingsRowKey.azureMinimumReviewers

        await viewModel.changePolicies(azurePolicies("main", reviewers: true), key: key)
        XCTAssertEqual(viewModel.uiState.azurePolicies?.requireMinimumReviewers, true)
        XCTAssertEqual(manager.savedRules.count, 1)
        XCTAssertEqual(actions(.saveBranchProtection).count, 1)

        manager.rulesError = CodeHostError.server(statusCode: 500)
        await viewModel.changePolicies(azurePolicies("main", reviewers: false), key: key)

        XCTAssertEqual(viewModel.uiState.azurePolicies?.requireMinimumReviewers, true, "restored")
        XCTAssertTrue(viewModel.uiState.hasFailed(key))
        XCTAssertEqual(viewModel.uiState.failedChange, .policies(azurePolicies("main", reviewers: false), key: key))

        manager.rulesError = nil
        await viewModel.retry()
        XCTAssertEqual(viewModel.uiState.azurePolicies?.requireMinimumReviewers, false)
        XCTAssertFalse(viewModel.uiState.hasFailed(key))
    }

    func testAzureMergeTypesKeepOneAllowed() async {
        var policies = AzureBranchPolicies(branch: "main")
        policies.limitMergeTypes = true
        policies.allowNoFastForward = false
        policies.allowRebase = false
        policies.allowRebaseMerge = false

        XCTAssertFalse(policies.set(.squash, allowed: false))
        XCTAssertEqual(policies.allowedMergeTypes, [.squash])

        let manager = MockRepositorySettingsManager(host: .azureDevOps, settings: Self.azureSettings())
        manager.rules = ["main": .azure(policies)]
        let viewModel = await loaded(manager)
        var none = policies
        none.allowSquash = false

        let result = await viewModel.savePolicies(none)

        XCTAssertEqual(result, .failed(CodeRepositorySettingsCopy.atLeastOneMergeType))
        XCTAssertTrue(manager.savedRules.isEmpty)
    }

    // MARK: - Forms

    func testTextFieldsValidateWhatTheyTake() {
        XCTAssertNil(CodeRepositorySettingsTextField.name.validated("  "))
        XCTAssertNil(CodeRepositorySettingsTextField.name.validated("two words"))
        XCTAssertEqual(CodeRepositorySettingsTextField.name.validated(" hello "), "hello")
        XCTAssertEqual(CodeRepositorySettingsTextField.description.validated("  "), "")
        XCTAssertEqual(CodeRepositorySettingsTextField.homepage.validated("example.com"), "https://example.com")
        XCTAssertEqual(CodeRepositorySettingsTextField.homepage.validated("http://example.com/a"), "http://example.com/a")
        XCTAssertEqual(CodeRepositorySettingsTextField.homepage.validated(""), "")
        XCTAssertNil(CodeRepositorySettingsTextField.homepage.validated("not a site"))
        XCTAssertNil(CodeRepositorySettingsTextField.homepage.validated("ftp://example.com"))
        XCTAssertEqual(CodeRepositorySettingsTextField.displayHomepage("https://example.com/"), "example.com")
    }

    func testTopicsFollowTheHostsRules() {
        XCTAssertEqual(CodeRepositoryTopics.normalized("Swift UI", host: .github), "swift-ui")
        XCTAssertNil(CodeRepositoryTopics.normalized("c++", host: .github))
        XCTAssertNil(CodeRepositoryTopics.normalized(String(repeating: "a", count: 51), host: .github))
        XCTAssertEqual(CodeRepositoryTopics.normalized("Swift UI", host: .gitlab), "Swift UI")
        XCTAssertNil(CodeRepositoryTopics.normalized("a,b", host: .gitlab))
        XCTAssertNil(CodeRepositoryTopics.adding("ios", to: ["ios"], host: .github), "no duplicate")
        XCTAssertEqual(CodeRepositoryTopics.adding("swift", to: ["ios"], host: .github), ["ios", "swift"])
        let full = (1...20).map { "t\($0)" }
        XCTAssertNil(CodeRepositoryTopics.adding("one-more", to: full, host: .github), "GitHub keeps 20")
    }
}

/// A value a `@Sendable` closure writes on the main actor.
@MainActor
final class SettingsTestBox<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
