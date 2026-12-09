import XCTest
import StackProtocols
@testable import StackConnect

/// The run sheet (plan `code-navigation.md`, phase 5, Runs board): runnable
/// workflows of the branch, branches, the inputs form and its validation,
/// free variables (GitLab, Azure DevOps), and what a run sends and reports.
@MainActor
final class CodeRunWorkflowViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var browser: MockCodeHostBrowser!
    private var writer: MockCodeHostCIWriter!
    private var factory: MockCIProviderFactory!
    private var finished: [(CodeCIActionOutcome, String)] = []

    private let account = CodeHostFixtures.account(.github, id: "gh-1")
    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")

    private let whiteLabel = CodeWorkflowInput(name: "white_label", summary: "White label", kind: .choice, defaultValue: nil,
                                               options: ["amperia", "amperia-qa"], isRequired: true)
    private let skipTests = CodeWorkflowInput(name: "skip_tests", summary: nil, kind: .boolean, defaultValue: "false", isRequired: false)
    private let buildCount = CodeWorkflowInput(name: "build_count", summary: nil, kind: .number, defaultValue: nil, isRequired: false)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        browser = MockCodeHostBrowser()
        writer = MockCodeHostCIWriter()
        factory = MockCIProviderFactory(provider: MockCodeHostProvider(host: .github), browser: browser, writer: writer)
        finished = []
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        browser = nil
        writer = nil
        factory = nil
        try await super.tearDown()
    }

    private func makeSUT(branch: String = "deploy/qa", repository: CodeRepository? = nil) -> CodeRunWorkflowViewModel {
        makeSUT(ref: .branch(branch), repository: repository)
    }

    private func makeSUT(ref: CodeRef, repository: CodeRepository? = nil) -> CodeRunWorkflowViewModel {
        let runner = CodeCIActionRunner(account: account, repository: repository ?? self.repository, featureFlags: CodeCIFixtures.writesOn,
                                        keychain: keychain, analytics: analytics, providers: factory,
                                        accessCache: CodeHostWriteAccessCache(notificationCenter: NotificationCenter()))
        return CodeRunWorkflowViewModel(repository: repository ?? self.repository, account: account, ref: ref, runner: runner,
                                        keychain: keychain, providers: factory) { [weak self] outcome, workflow in
            self?.finished.append((outcome, workflow.id))
        }
    }

    func testLoadReadsTheBranchesAndTheWorkflowsOfTheBranchAndPicksTheFirst() async {
        writer.workflowsResult = .success([CodeCIFixtures.workflow(inputs: [whiteLabel]), CodeCIFixtures.workflow("wf-build", name: "Build")])
        browser.branchesResult = .success([CodeBrowsingFixtures.branch("main", isDefault: true), CodeBrowsingFixtures.branch("feature/x")])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(writer.workflowRefs, ["deploy/qa"])
        XCTAssertEqual(sut.uiState.selectedWorkflowId, "wf-release")
        XCTAssertEqual(sut.uiState.branches, ["deploy/qa", "main", "feature/x"], "The sheet's branch is always offered")
        XCTAssertTrue(sut.uiState.canRun)
    }

    func testAnotherBranchListsItsOwnWorkflows() async {
        writer.workflowsResult = .success([CodeCIFixtures.workflow()])
        let sut = makeSUT()
        await sut.load()

        await sut.selectBranch("main")

        XCTAssertEqual(writer.workflowRefs, ["deploy/qa", "main"])
        XCTAssertEqual(sut.uiState.branch, "main")
    }

    func testOpenedOnATagItListsAndRunsOnTheTagUntilABranchIsPicked() async {
        writer.workflowsResult = .success([CodeCIFixtures.workflow("wf-build", name: "Build")])
        browser.branchesResult = .success([CodeBrowsingFixtures.branch("main", isDefault: true)])
        let sut = makeSUT(ref: .tag("v2.6.0"))

        await sut.load()

        XCTAssertEqual(sut.uiState.selectedRef, .tag("v2.6.0"))
        XCTAssertEqual(sut.uiState.branches, ["v2.6.0", "main"], "The sheet's tag is offered first")
        XCTAssertEqual(writer.workflowRefs, ["v2.6.0"])
        XCTAssertEqual(writer.workflowRefKinds, [.tag])

        await sut.run()
        XCTAssertEqual(writer.dispatches.first?.ref, "v2.6.0")
        XCTAssertEqual(writer.dispatchRefKinds, [.tag], "Azure DevOps needs refs/tags/ for it")

        await sut.selectBranch("main")
        XCTAssertEqual(sut.uiState.selectedRef, .branch("main"))
        XCTAssertEqual(writer.workflowRefKinds, [.tag, .branch])
    }

    func testNoRunnableWorkflowIsAnEmptyState() async {
        let sut = makeSUT()
        await sut.load()

        XCTAssertTrue(sut.uiState.workflows.isEmpty)
        XCTAssertTrue(sut.uiState.hasLoadedWorkflows)
        XCTAssertNil(sut.uiState.workflowsError)
        XCTAssertFalse(sut.uiState.canRun)
    }

    func testAFailedListingShowsItsError() async {
        writer.workflowsResult = .failure(.offline)
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.workflowsError, CodeHostError.offline.message(host: .github))
    }

    func testRequiredAndNumericInputsAreValidatedBeforeRunning() async {
        writer.workflowsResult = .success([CodeCIFixtures.workflow(inputs: [whiteLabel, skipTests, buildCount])])
        let sut = makeSUT()
        await sut.load()

        await sut.run()
        XCTAssertTrue(sut.uiState.showsValidation)
        XCTAssertEqual(sut.uiState.invalidInputs, ["white_label"])
        XCTAssertTrue(writer.dispatches.isEmpty, "Nothing is sent with a required input missing")

        sut.uiState.values["white_label"] = "amperia-qa"
        sut.uiState.values["build_count"] = "three"
        XCTAssertEqual(sut.uiState.invalidInputs, ["build_count"])
        sut.uiState.values["build_count"] = "3"
        XCTAssertTrue(sut.uiState.invalidInputs.isEmpty)

        await sut.run()

        let sent = writer.dispatches.first
        XCTAssertEqual(sent?.workflow, "wf-release")
        XCTAssertEqual(sent?.ref, "deploy/qa")
        XCTAssertEqual(sent?.inputs, ["white_label": "amperia-qa", "skip_tests": "false", "build_count": "3"],
                       "Defaults are sent too")
        XCTAssertEqual(finished.count, 1)
        let action = analytics.actions(of: .runWorkflow).first
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.count], .int(3))
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.screenName], .string("code_run_workflow"))
    }

    func testVariablesAreAddedRemovedAndSentWithAName() async {
        let gitlab = CodeHostFixtures.repository(.gitlab, path: "north/app", id: "42")
        writer.workflowsResult = .success([CodeCIFixtures.workflow("pipeline", name: "Pipeline", acceptsVariables: true)])
        let sut = makeSUT(branch: "main", repository: gitlab)
        await sut.load()

        sut.addVariable()
        sut.addVariable()
        sut.addVariable()
        sut.uiState.variables[0].key = " WHITE_LABEL "
        sut.uiState.variables[0].value = "amperia"
        sut.uiState.variables[1].value = "no name"
        sut.removeVariable(sut.uiState.variables[2].id)
        XCTAssertEqual(sut.uiState.variables.count, 2)

        await sut.run()

        XCTAssertEqual(writer.dispatches.first?.inputs, ["WHITE_LABEL": "amperia"], "Rows without a name are left out")
    }

    func testVariablesAreIgnoredForAWorkflowWithoutThem() {
        var state = CodeRunWorkflowUiState(repository: repository, branch: "main")
        state.workflows = [CodeCIFixtures.workflow()]
        state.selectedWorkflowId = "wf-release"
        state.variables = [CodeRunWorkflowVariable(key: "X", value: "1")]

        XCTAssertEqual(state.parameters, [:])
    }

    func testOtherFailuresStayInTheSheetAndAReadOnlyTokenGoesBackToTheOwner() async {
        writer.workflowsResult = .success([CodeCIFixtures.workflow()])
        writer.dispatchResult = .failure(.actionRejected)
        let sut = makeSUT()
        await sut.load()

        await sut.run()
        XCTAssertTrue(finished.isEmpty, "The sheet stays up")
        XCTAssertEqual(sut.uiState.errorMessage, CodeHostError.actionRejected.message(host: .github))
        XCTAssertFalse(sut.uiState.isRunning)

        writer.dispatchResult = .failure(.missingScope)
        await sut.run()
        XCTAssertEqual(finished.first?.0, .needsWriteAccess)
    }
}
