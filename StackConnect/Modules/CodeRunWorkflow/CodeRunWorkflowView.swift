import SwiftUI

// MARK: - Factory

@MainActor
struct CodeRunWorkflowViewFactory {
    /// The run sheet of `repository`, on `ref` (a branch or a tag) first.
    /// `onFinish` gets the outcome once the run started or the token turned
    /// out to only read.
    static func build(repository: CodeRepository, account: AccountModel, ref: CodeRef, runner: CodeCIActionRunner,
                      onFinish: @escaping @MainActor (CodeCIActionOutcome, CodeWorkflow) -> Void,
                      onCancel: @escaping () -> Void) -> some View {
        CodeRunWorkflowEntry(repository: repository, account: account, ref: ref, runner: runner,
                             onFinish: onFinish, onCancel: onCancel)
    }
}

// MARK: - Entry

private struct CodeRunWorkflowEntry: View {
    @StateObject private var viewModel: CodeRunWorkflowViewModel
    let onCancel: () -> Void

    init(repository: CodeRepository, account: AccountModel, ref: CodeRef, runner: CodeCIActionRunner,
         onFinish: @escaping @MainActor (CodeCIActionOutcome, CodeWorkflow) -> Void, onCancel: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: CodeRunWorkflowViewModel(repository: repository, account: account, ref: ref,
                                                                         runner: runner, onFinish: onFinish))
        self.onCancel = onCancel
    }

    var body: some View {
        CodeRunWorkflowView(viewModel: viewModel, onCancel: onCancel)
    }
}

// MARK: - View

/// The run sheet (Runs board): workflow, branch, the workflow's inputs or
/// free variables, and "Run on <branch>".
struct CodeRunWorkflowView<ViewModel: CodeRunWorkflowViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onCancel: () -> Void

    private var state: CodeRunWorkflowUiState { viewModel.uiState }
    private var host: CodeHostKind { state.repository.host }

    var body: some View {
        NavigationStack {
            Form {
                buildContent()
            }
            .navigationTitle(CodeRunWorkflowCopy.title(host))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(CodeCIActionsCopy.cancel, button: .cancel, on: .codeRunWorkflow) {
                        onCancel()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                buildRunButton()
            }
            .disabled(state.isRunning)
        }
        .trackScreen(.codeRunWorkflow)
        .task { await viewModel.load() }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if let error = state.workflowsError, state.workflows.isEmpty {
            buildBranchSection()
            Section {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        } else if state.workflows.isEmpty, state.isLoadingWorkflows || !state.hasLoadedWorkflows {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if state.workflows.isEmpty {
            buildBranchSection()
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(CodeRunWorkflowCopy.noWorkflows)
                        .font(.headline)
                    Text(CodeRunWorkflowCopy.noWorkflowsHint(host))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("codeRunWorkflow.empty")
            }
        } else {
            buildWorkflowSection()
            buildBranchSection()
            if let workflow = state.selectedWorkflow {
                buildInputsSection(workflow)
                if workflow.acceptsVariables {
                    buildVariablesSection()
                }
            }
            if let error = state.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("codeRunWorkflow.error")
                }
            }
        }
    }

    private func buildWorkflowSection() -> some View {
        Section {
            Picker(CodeRunWorkflowCopy.workflowLabel(host), selection: Binding(
                get: { state.selectedWorkflowId ?? "" },
                set: { viewModel.selectWorkflow($0) }
            )) {
                ForEach(state.workflows) { workflow in
                    Text(workflow.name).tag(workflow.id)
                }
            }
            .accessibilityIdentifier("codeRunWorkflow.workflow")
        } footer: {
            if host == .github {
                Text(CodeRunWorkflowCopy.githubFootnote)
            }
        }
    }

    private func buildBranchSection() -> some View {
        Section {
            Picker(PipelineRunDetailCopy.branch, selection: Binding(
                get: { state.branch },
                set: { branch in Task { await viewModel.selectBranch(branch) } }
            )) {
                ForEach(state.branches, id: \.self) { branch in
                    Text(branch).tag(branch)
                }
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("codeRunWorkflow.branch")
            if state.isLoadingWorkflows, !state.workflows.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func buildInputsSection(_ workflow: CodeWorkflow) -> some View {
        if !workflow.inputs.isEmpty {
            Section {
                ForEach(workflow.inputs) { input in
                    buildInput(input)
                }
            } header: {
                Text(CodeRunWorkflowCopy.inputs)
            }
        }
    }

    @ViewBuilder
    private func buildInput(_ input: CodeWorkflowInput) -> some View {
        let isInvalid = state.showsValidation && state.invalidInputs.contains(input.name)
        VStack(alignment: .leading, spacing: 6) {
            switch input.kind {
            case .boolean:
                Toggle(isOn: Binding(
                    get: { state.value(of: input) == "true" },
                    set: { viewModel.uiState.values[input.name] = $0 ? "true" : "false" }
                )) {
                    buildInputLabel(input)
                }
            case .choice:
                Picker(selection: Binding(
                    get: { state.value(of: input) },
                    set: { viewModel.uiState.values[input.name] = $0 }
                )) {
                    if !input.options.contains(state.value(of: input)) {
                        Text(verbatim: "—").tag(state.value(of: input))
                    }
                    ForEach(input.options, id: \.self) { option in
                        Text(verbatim: option).tag(option)
                    }
                } label: {
                    buildInputLabel(input)
                }
            case .string, .number:
                buildInputLabel(input)
                TextField(input.defaultValue ?? input.name, text: Binding(
                    get: { state.value(of: input) },
                    set: { viewModel.uiState.values[input.name] = $0 }
                ))
                .keyboardType(input.kind == .number ? .numbersAndPunctuation : .default)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .textFieldStyle(.roundedBorder)
            }
            if isInvalid {
                Text(input.kind == .number ? CodeRunWorkflowCopy.enterNumber : CodeRunWorkflowCopy.fillRequired)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("codeRunWorkflow.input.\(input.name)")
    }

    private func buildInputLabel(_ input: CodeWorkflowInput) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: input.name)
                    .font(.subheadline.monospaced())
                if input.isRequired {
                    Text(CodeRunWorkflowCopy.required)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            if let summary = input.summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func buildVariablesSection() -> some View {
        Section {
            ForEach($viewModel.uiState.variables) { $variable in
                HStack(spacing: 8) {
                    TextField(CodeRunWorkflowCopy.key, text: $variable.key)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField(CodeRunWorkflowCopy.value, text: $variable.value)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    StackTrackedButton(.removeVariable, on: .codeRunWorkflow) {
                        viewModel.removeVariable(variable.id)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text(CodeRunWorkflowCopy.removeVariable))
                }
            }
            StackTrackedButton(.addVariable, on: .codeRunWorkflow) {
                viewModel.addVariable()
            } label: {
                Label(CodeRunWorkflowCopy.addVariable, systemImage: "plus.circle.fill")
            }
            .accessibilityIdentifier("codeRunWorkflow.addVariable")
        } header: {
            Text(CodeRunWorkflowCopy.variables)
        } footer: {
            Text(CodeRunWorkflowCopy.variablesFootnote(host))
        }
    }

    // MARK: - Run

    private func buildRunButton() -> some View {
        StackTrackedButton(.startRun, on: .codeRunWorkflow) {
            Task { await viewModel.run() }
        } label: {
            HStack(spacing: 8) {
                if state.isRunning {
                    ProgressView()
                }
                Text(CodeRunWorkflowCopy.runOn(state.branch))
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!state.canRun)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityIdentifier("codeRunWorkflow.run")
    }
}

// MARK: - Copy

enum CodeRunWorkflowCopy {

    static func title(_ host: CodeHostKind) -> String {
        host == .github
            ? String(localized: "code.write.run.title.workflow", defaultValue: "Run Workflow",
                     comment: "Code navigation, GitHub: title of the sheet that runs a workflow by hand.")
            : String(localized: "code.write.run.title.pipeline", defaultValue: "Run Pipeline",
                     comment: "Code navigation, GitLab and Azure DevOps: title of the sheet that runs a pipeline by hand.")
    }

    static func workflowLabel(_ host: CodeHostKind) -> String {
        host == .github
            ? String(localized: "code.write.run.workflow", defaultValue: "Workflow",
                     comment: "Code navigation, GitHub: label of the picker of the workflow to run.")
            : String(localized: "code.write.run.pipeline", defaultValue: "Pipeline",
                     comment: "Code navigation, GitLab and Azure DevOps: label of the picker of the pipeline to run.")
    }

    static let runButton = String(localized: "code.write.run.button", defaultValue: "Run",
                                  comment: "Code navigation: toolbar button of the Runs screen that opens the sheet to run a workflow or pipeline by hand.")
    static let githubFootnote = String(localized: "code.write.run.githubFootnote",
                                       defaultValue: "Only workflows that can be run by hand are listed. The fields come from the workflow's own inputs.",
                                       comment: "Code navigation, GitHub: footer of the workflow picker of the run sheet.")
    static let noWorkflows = String(localized: "code.write.run.noWorkflows", defaultValue: "No workflow here can be run manually",
                                    comment: "Code navigation: the run sheet found nothing that can be run by hand on this branch.")
    static let inputs = String(localized: "code.write.run.inputs", defaultValue: "Inputs",
                               comment: "Code navigation, GitHub: header of the workflow's inputs in the run sheet.")
    static let variables = String(localized: "code.write.run.variables", defaultValue: "Variables",
                                  comment: "Code navigation, GitLab and Azure DevOps: header of the free variables of the run sheet.")
    static let addVariable = String(localized: "code.write.run.addVariable", defaultValue: "Add Variable",
                                    comment: "Code navigation: adds a name / value row to the variables of the run sheet.")
    static let removeVariable = String(localized: "code.write.run.removeVariable", defaultValue: "Remove Variable",
                                       comment: "Code navigation: accessibility label of the button removing a variable row of the run sheet.")
    static let key = String(localized: "Key")
    static let value = String(localized: "Value")
    static let required = String(localized: "Required")
    static let fillRequired = String(localized: "code.write.run.fillRequired", defaultValue: "Fill this in to run.",
                                     comment: "Code navigation: under a required workflow input left empty (or a choice not picked).")
    static let enterNumber = String(localized: "code.write.run.enterNumber", defaultValue: "Enter a number.",
                                    comment: "Code navigation: under a numeric workflow input that isn't a number.")

    static func noWorkflowsHint(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.write.run.noWorkflows.github",
                          defaultValue: "A workflow shows up here when its file on this branch has workflow_dispatch among its triggers.",
                          comment: "Code navigation, GitHub: why no workflow can be run. workflow_dispatch is GitHub's trigger name.")
        case .gitlab:
            return String(localized: "code.write.run.noWorkflows.gitlab",
                          defaultValue: "This project has no pipeline to run.",
                          comment: "Code navigation, GitLab: why no pipeline can be run.")
        case .azureDevOps:
            return String(localized: "code.write.run.noWorkflows.azure",
                          defaultValue: "Only enabled YAML pipelines of this repository can be run from here.",
                          comment: "Code navigation, Azure DevOps: why no pipeline can be run.")
        }
    }

    static func variablesFootnote(_ host: CodeHostKind) -> String {
        host == .azureDevOps
            ? String(localized: "code.write.run.variables.azure",
                     defaultValue: "Azure DevOps only accepts variables marked as settable at queue time in the pipeline.",
                     comment: "Code navigation, Azure DevOps: footer of the variables of the run sheet.")
            : String(localized: "code.write.run.variables.gitlab",
                     defaultValue: "Sent as pipeline variables: they replace variables of the same name.",
                     comment: "Code navigation, GitLab: footer of the variables of the run sheet.")
    }

    static func runOn(_ branch: String) -> String {
        String(localized: "code.write.run.runOn", defaultValue: "Run on \(branch)",
               comment: "Code navigation: the run sheet's main button. The placeholder is the branch.")
    }
}
