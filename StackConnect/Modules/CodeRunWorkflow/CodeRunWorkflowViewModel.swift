import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRunWorkflowViewModelProtocol: ObservableObject {
    var uiState: CodeRunWorkflowUiState { get set }
    /// First appearance: the branches and the runnable workflows of the
    /// branch.
    func load() async
    /// Another branch was picked: its runnable workflows (GitHub reads them
    /// from the files at that branch).
    func selectBranch(_ branch: String) async
    func selectWorkflow(_ id: String)
    func addVariable()
    func removeVariable(_ id: UUID)
    /// "Run on <branch>": validates, then runs the workflow; the outcome goes
    /// to the sheet's owner (`onFinish`), a failure other than a read-only
    /// token stays here.
    func run() async
}

// MARK: - UiState

/// A free-form variable row (GitLab, Azure DevOps).
struct CodeRunWorkflowVariable: Identifiable, Equatable {
    let id: UUID
    var key = ""
    var value = ""

    init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }
}

struct CodeRunWorkflowUiState {
    let repository: CodeRepository
    /// The picked branch's name, or the sheet's tag (`tag`).
    var branch: String
    /// The tag the sheet was opened on (Runs of a tag); picking it again in
    /// the list runs on the tag.
    let tag: String?
    /// Branch names, the default one first; the selected one is always in
    /// (the sheet's tag first when it was opened on one).
    var branches: [String] = []
    var workflows: [CodeWorkflow] = []
    var selectedWorkflowId: String?
    /// Typed or picked values, by input name (missing ⇒ the default).
    var values: [String: String] = [:]
    var variables: [CodeRunWorkflowVariable] = []
    var isLoadingWorkflows = false
    var hasLoadedWorkflows = false
    var workflowsError: String?
    var isRunning = false
    /// "Run" was tapped with an input missing or wrong: the fields say so.
    var showsValidation = false
    /// Why the run failed (other than a read-only token).
    var errorMessage: String?

    init(repository: CodeRepository, branch: String) {
        self.init(repository: repository, ref: .branch(branch))
    }

    init(repository: CodeRepository, ref: CodeRef) {
        self.repository = repository
        self.branch = ref.name
        self.tag = ref.isTag ? ref.name : nil
        self.branches = [ref.name]
    }

    /// What runs: the sheet's tag while it's picked, else the branch.
    var selectedRef: CodeRef {
        branch == tag ? .tag(branch) : .branch(branch)
    }

    var selectedWorkflow: CodeWorkflow? {
        workflows.first { $0.id == selectedWorkflowId }
    }

    /// The value an input runs with: typed / picked, else its default.
    func value(of input: CodeWorkflowInput) -> String {
        if let value = values[input.name] { return value }
        return input.defaultValue ?? (input.kind == .boolean ? "false" : "")
    }

    /// The inputs whose value isn't acceptable (required and empty, not one
    /// of the options, not a number).
    var invalidInputs: Set<String> {
        guard let workflow = selectedWorkflow else { return [] }
        return Set(workflow.inputs.filter { !$0.accepts(value(of: $0)) }.map(\.name))
    }

    var canRun: Bool {
        selectedWorkflow != nil && !isRunning && !isLoadingWorkflows
    }

    /// What is sent: every input's value, then the variables with a name
    /// (trimmed; a later row wins over an earlier one with the same name).
    var parameters: [String: String] {
        var result: [String: String] = [:]
        for input in selectedWorkflow?.inputs ?? [] {
            let value = value(of: input)
            if !value.isEmpty { result[input.name] = value }
        }
        if selectedWorkflow?.acceptsVariables == true {
            for variable in variables {
                let key = variable.key.trimmingCharacters(in: .whitespaces)
                if !key.isEmpty { result[key] = variable.value }
            }
        }
        return result
    }
}

// MARK: - Implementation

/// The Runs screen's run sheet (plan `code-navigation.md`, phase 5, Runs
/// board): pick a workflow that can be run by hand (GitHub: those with
/// `workflow_dispatch`; GitLab: the project's pipeline; Azure DevOps: its
/// YAML pipelines), a branch, fill the workflow's inputs (GitHub) or free
/// variables (GitLab, Azure DevOps), then "Run on <branch>".
@MainActor
final class CodeRunWorkflowViewModel: CodeRunWorkflowViewModelProtocol {

    @Published var uiState: CodeRunWorkflowUiState

    private let account: AccountModel
    private let runner: CodeCIActionRunner
    private let keychain: KeyStorable
    private let providers: any CodeHostProviderMaking
    private let onFinish: @MainActor (CodeCIActionOutcome, CodeWorkflow) -> Void
    /// Bumped by every workflow listing: answers of an older one are dropped.
    private var generation = 0

    init(
        repository: CodeRepository,
        account: AccountModel,
        ref: CodeRef,
        runner: CodeCIActionRunner,
        keychain: KeyStorable = KeychainStorable.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        onFinish: @escaping @MainActor (CodeCIActionOutcome, CodeWorkflow) -> Void
    ) {
        self.uiState = CodeRunWorkflowUiState(repository: repository, ref: ref)
        self.account = account
        self.runner = runner
        self.keychain = keychain
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.onFinish = onFinish
    }

    func load() async {
        guard !uiState.hasLoadedWorkflows, !uiState.isLoadingWorkflows else { return }
        async let branches: Void = loadBranches()
        await loadWorkflows()
        await branches
    }

    func selectBranch(_ branch: String) async {
        guard branch != uiState.branch else { return }
        uiState.branch = branch
        uiState.errorMessage = nil
        await loadWorkflows()
    }

    func selectWorkflow(_ id: String) {
        guard id != uiState.selectedWorkflowId else { return }
        uiState.selectedWorkflowId = id
        uiState.values = [:]
        uiState.showsValidation = false
        uiState.errorMessage = nil
    }

    func addVariable() {
        uiState.variables.append(CodeRunWorkflowVariable())
    }

    func removeVariable(_ id: UUID) {
        uiState.variables.removeAll { $0.id == id }
    }

    func run() async {
        guard uiState.canRun, let workflow = uiState.selectedWorkflow else { return }
        guard uiState.invalidInputs.isEmpty else {
            uiState.showsValidation = true
            return
        }
        uiState.errorMessage = nil
        uiState.isRunning = true
        defer { uiState.isRunning = false }
        let parameters = uiState.parameters
        let outcome = await runner.perform(.dispatch(workflow, ref: uiState.selectedRef, inputs: parameters), screen: .codeRunWorkflow,
                                           extraParameters: [AnalyticsParameterKey.count: .int(parameters.count)])
        switch outcome {
        case .succeeded, .needsWriteAccess:
            onFinish(outcome, workflow)
        case .failed(let error):
            uiState.errorMessage = error.message(host: uiState.repository.host)
        }
    }

    // MARK: - Loading

    private func loadWorkflows() async {
        generation += 1
        let generation = generation
        let repository = uiState.repository
        let ref = uiState.selectedRef
        guard let writer = providers.makeCIWriter(for: account, keychain: keychain) else {
            uiState.workflowsError = CodeBrowsingCopy.noCredentials
            uiState.hasLoadedWorkflows = true
            return
        }
        uiState.isLoadingWorkflows = true
        defer {
            if generation == self.generation {
                uiState.isLoadingWorkflows = false
                uiState.hasLoadedWorkflows = true
            }
        }
        do {
            let workflows = try await writer.runnableWorkflows(in: repository, ref: ref)
            guard generation == self.generation else { return }
            uiState.workflows = workflows
            uiState.workflowsError = nil
            if uiState.selectedWorkflow == nil {
                uiState.selectedWorkflowId = workflows.first?.id
                uiState.values = [:]
            }
        } catch {
            guard generation == self.generation else { return }
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRunWorkflow] Workflows failed: \(codeHostError.category, privacy: .public)")
            uiState.workflows = []
            uiState.selectedWorkflowId = nil
            uiState.workflowsError = codeHostError.message(host: repository.host)
        }
    }

    /// Best effort: without them the picker only has the current branch.
    private func loadBranches() async {
        guard let browser = providers.makeBrowser(for: account, keychain: keychain) else { return }
        do {
            let branches = try await browser.branches(in: uiState.repository).map(\.name)
            var names = branches
            if !names.contains(uiState.branch) { names.insert(uiState.branch, at: 0) }
            uiState.branches = names
        } catch {
            Log.print.notice("[CodeRunWorkflow] Branches failed: \(CodeHostError.from(error).category, privacy: .public)")
        }
    }
}
