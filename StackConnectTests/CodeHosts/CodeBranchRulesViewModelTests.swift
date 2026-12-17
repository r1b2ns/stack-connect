import XCTest
import StackProtocols
@testable import StackConnect

/// Repository Settings' branch rules sheet (GitHub protection, GitLab
/// protected branches), the screen's summaries after a save, and the
/// visibility and merge sheets' rules.
@MainActor
final class CodeBranchRulesViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var accessCache: CodeHostWriteAccessCache!

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        accessCache = CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        accessCache = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private final class Recorder {
        var changes: [(CodeBranchRules?, String)] = []
        var access: [CodeRepositorySettingsAccess] = []
    }

    private func runner(_ manager: MockRepositorySettingsManager) -> CodeRepositorySettingsRunner {
        let provider: ProviderType = manager.host == .gitlab ? .gitlab : .github
        let account = CodeHostFixtures.account(provider, id: "acc-\(manager.host.rawValue)")
        CodeHostCredentials(host: manager.host, token: "t", organization: nil).save(accountId: account.id, keychain: keychain)
        return CodeRepositorySettingsRunner(account: account, repository: CodeHostFixtures.repository(manager.host, path: "octocat/hello"),
                                            keychain: keychain, analytics: analytics,
                                            providers: MockRepositorySettingsProviderFactory(manager: manager, browser: MockCodeHostBrowser()),
                                            accessCache: accessCache)
    }

    private func make(_ manager: MockRepositorySettingsManager, branch: String?, protectedNames: [String] = [],
                      recorder: Recorder) -> CodeBranchRulesViewModel {
        CodeBranchRulesViewModel(branch: branch, protectedNames: protectedNames, runner: runner(manager),
                                 onChange: { recorder.changes.append(($0, $1)) },
                                 onAccess: { recorder.access.append($0) })
    }

    private func gitHub() -> MockRepositorySettingsManager {
        MockRepositorySettingsManager(host: .github, settings: CodeRepositorySettingsViewModelTests.gitHubSettings())
    }

    // MARK: - GitHub protection

    func testAnUnprotectedBranchStartsFromTheDefaultsWithoutRemove() async {
        let viewModel = make(gitHub(), branch: "main", recorder: Recorder())

        await viewModel.load()

        XCTAssertEqual(viewModel.uiState.rules, .github(GitHubBranchProtection(branch: "main")))
        XCTAssertFalse(viewModel.uiState.existed)
        XCTAssertFalse(viewModel.uiState.canRemove)
        XCTAssertTrue(viewModel.uiState.canSave, "protecting it is a change by itself")
    }

    func testAProtectedBranchSavesOnlyOnceEdited() async {
        let manager = gitHub()
        var protection = GitHubBranchProtection(branch: "main")
        protection.requiredApprovals = 2
        manager.rules = ["main": .github(protection)]
        let recorder = Recorder()
        let viewModel = make(manager, branch: "main", recorder: recorder)
        await viewModel.load()

        XCTAssertTrue(viewModel.uiState.existed)
        XCTAssertFalse(viewModel.uiState.canSave)
        XCTAssertTrue(viewModel.uiState.canRemove)

        protection.requiredApprovals = 3
        protection.requireLinearHistory = true
        viewModel.update(.github(protection))
        let result = await viewModel.save()

        XCTAssertEqual(result, .saved)
        XCTAssertEqual(manager.savedRules, [.github(protection)])
        XCTAssertEqual(recorder.changes.first?.0, .github(protection))
        XCTAssertEqual(recorder.changes.first?.1, "main")
        XCTAssertFalse(viewModel.uiState.canSave)
        XCTAssertEqual(analytics.trackedEvents.filter {
            $0.parameters[AnalyticsParameterKey.actionName] == .string(AnalyticsAction.saveBranchProtection.rawValue)
        }.count, 1)
    }

    func testRemovingTellsTheScreen() async {
        let manager = gitHub()
        manager.rules = ["main": .github(GitHubBranchProtection(branch: "main"))]
        let recorder = Recorder()
        let viewModel = make(manager, branch: "main", recorder: recorder)
        await viewModel.load()

        let result = await viewModel.remove()

        XCTAssertEqual(result, .saved)
        XCTAssertEqual(manager.removedRules, ["main"])
        XCTAssertNil(recorder.changes.first?.0)
        XCTAssertEqual(recorder.changes.first?.1, "main")
    }

    func testAPlanRefusalIsShownInTheSheet() async {
        let manager = gitHub()
        manager.rulesError = CodeRepositorySettingsError.planRequired
        let recorder = Recorder()
        let viewModel = make(manager, branch: "main", recorder: recorder)
        await viewModel.load()

        let result = await viewModel.save()

        XCTAssertEqual(result, .failed(CodeRepositorySettingsCopy.errorMessage(CodeRepositorySettingsError.planRequired, host: .github)))
        XCTAssertTrue(recorder.changes.isEmpty)
    }

    func testAPlanLimitOnTheReadShowsThePlanNoticeAndNoAccessChange() async {
        let manager = gitHub()
        manager.readRulesError = CodeRepositorySettingsError.planRequired
        let recorder = Recorder()
        let viewModel = make(manager, branch: "main", recorder: recorder)

        await viewModel.load()

        XCTAssertTrue(viewModel.uiState.needsPaidPlan)
        XCTAssertNil(viewModel.uiState.loadError, "The notice replaces the generic error")
        XCTAssertFalse(viewModel.uiState.canSave)
        XCTAssertTrue(recorder.access.isEmpty, "Neither the read-only nor the no-admin state")
    }

    func testAReadOnlyTokenClosesTheSheetAndTellsTheScreen() async {
        let manager = gitHub()
        manager.rulesError = CodeHostError.missingScope
        let recorder = Recorder()
        let viewModel = make(manager, branch: "main", recorder: recorder)
        await viewModel.load()

        let result = await viewModel.save()

        XCTAssertEqual(result, .blocked)
        XCTAssertEqual(recorder.access, [.readOnlyToken])
    }

    // MARK: - GitLab protected branches

    func testANewGitLabBranchNeedsAFreeName() async {
        let manager = MockRepositorySettingsManager(host: .gitlab, settings: CodeRepositorySettingsViewModelTests.gitHubSettings())
        let recorder = Recorder()
        let viewModel = make(manager, branch: nil, protectedNames: ["main"], recorder: recorder)
        await viewModel.load()

        XCTAssertTrue(viewModel.uiState.isNew)
        XCTAssertFalse(viewModel.uiState.canSave, "no name yet")
        XCTAssertFalse(viewModel.uiState.canRemove)

        viewModel.update(.gitlab(GitLabProtectedBranch(name: "main")))
        XCTAssertFalse(viewModel.uiState.canSave, "already protected")

        viewModel.update(.gitlab(GitLabProtectedBranch(name: " release/* ", pushAccess: .noOne, mergeAccess: .developers)))
        XCTAssertTrue(viewModel.uiState.canSave)
        let result = await viewModel.save()

        XCTAssertEqual(result, .saved)
        XCTAssertEqual(manager.savedRules, [.gitlab(GitLabProtectedBranch(name: "release/*", pushAccess: .noOne, mergeAccess: .developers))])
        XCTAssertEqual(recorder.changes.first?.1, "release/*")
        XCTAssertTrue(manager.rulesReads.isEmpty, "a new branch reads nothing")
    }

    // MARK: - The screen after a save

    func testTheScreenFollowsSavedAndRemovedRules() async {
        let manager = gitHub()
        let viewModel = CodeRepositorySettingsViewModel(
            repository: CodeHostFixtures.repository(.github, path: "octocat/hello"),
            account: {
                let account = CodeHostFixtures.account(.github, id: "screen")
                CodeHostCredentials(host: .github, token: "t", organization: nil).save(accountId: account.id, keychain: keychain)
                return account
            }(),
            keychain: keychain, analytics: analytics,
            providers: MockRepositorySettingsProviderFactory(manager: manager, browser: MockCodeHostBrowser()), accessCache: accessCache)
        await viewModel.load()
        var protection = GitHubBranchProtection(branch: "main")
        protection.requiredApprovals = 4

        viewModel.branchRulesDidChange(.github(protection), branch: "main")
        XCTAssertEqual(viewModel.uiState.settings?.github?.defaultBranchProtection, protection)
        XCTAssertEqual(viewModel.toastMessage?.text, CodeRepositorySettingsCopy.saved(.github))

        viewModel.branchRulesDidChange(nil, branch: "main")
        XCTAssertNil(viewModel.uiState.settings?.github?.defaultBranchProtection)
    }

    // MARK: - Sheet rules

    func testVisibilityNeedsAnotherChoiceAndTheExactName() {
        XCTAssertFalse(CodeRepositoryVisibilityConfirmation.canChange(from: .public, to: .public, name: "hello", typed: "hello"))
        XCTAssertFalse(CodeRepositoryVisibilityConfirmation.canChange(from: .public, to: .private, name: "hello", typed: "Hello"))
        XCTAssertFalse(CodeRepositoryVisibilityConfirmation.canChange(from: .public, to: .private, name: "hello", typed: ""))
        XCTAssertTrue(CodeRepositoryVisibilityConfirmation.canChange(from: .public, to: .private, name: "hello", typed: "hello "))
    }

    func testSummariesListWhatIsAllowed() {
        XCTAssertEqual(CodeRepositorySettingsCopy.methodsSummary(
            GitHubMergeOptions(allowMergeCommit: false, allowSquashMerge: true, allowRebaseMerge: true)), "Squash, Rebase")
        var policies = AzureBranchPolicies(branch: "main")
        XCTAssertEqual(CodeRepositorySettingsCopy.mergeTypesSummary(policies), CodeRepositorySettingsCopy.off)
        policies.limitMergeTypes = true
        policies.allowNoFastForward = false
        policies.allowRebaseMerge = false
        XCTAssertEqual(CodeRepositorySettingsCopy.mergeTypesSummary(policies), "Squash, Rebase")
    }
}
