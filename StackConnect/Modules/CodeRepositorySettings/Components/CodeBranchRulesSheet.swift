import SwiftUI

// MARK: - Factory

@MainActor
struct CodeBranchRulesSheetFactory {
    /// `branch` `nil`: a new GitLab protected branch.
    static func build(branch: String?, protectedNames: [String] = [], runner: CodeRepositorySettingsRunner,
                      onChange: @escaping (CodeBranchRules?, String) -> Void,
                      onAccess: @escaping (CodeRepositorySettingsAccess) -> Void) -> some View {
        CodeBranchRulesEntry(branch: branch, protectedNames: protectedNames, runner: runner, onChange: onChange, onAccess: onAccess)
    }
}

private struct CodeBranchRulesEntry: View {
    @StateObject private var viewModel: CodeBranchRulesViewModel

    init(branch: String?, protectedNames: [String], runner: CodeRepositorySettingsRunner,
         onChange: @escaping (CodeBranchRules?, String) -> Void, onAccess: @escaping (CodeRepositorySettingsAccess) -> Void) {
        _viewModel = StateObject(wrappedValue: CodeBranchRulesViewModel(branch: branch, protectedNames: protectedNames, runner: runner,
                                                                        onChange: onChange, onAccess: onAccess))
    }

    var body: some View {
        CodeBranchRulesSheet(viewModel: viewModel)
    }
}

// MARK: - View

/// Protect a branch: GitHub's classic protection (pull request and
/// approvals 0–6, status checks, conversations, linear history, force pushes
/// and deletions, admins) or a GitLab protected branch (who pushes, who
/// merges, force push). Save sends every rule at once; "Remove Protection"
/// / "Unprotect" after a confirmation.
struct CodeBranchRulesSheet<ViewModel: CodeBranchRulesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingRemove = false
    @State private var isRemoving = false
    @State private var removeError: String?
    @State private var newCheck = ""

    private var state: CodeBranchRulesUiState { viewModel.uiState }

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: title, canSave: state.canSave && !isRemoving,
                                            identifier: "codeRepositorySettings.protectionSheet") {
            await viewModel.save()
        } content: {
            if state.needsPaidPlan {
                Section {
                    CodeGitHubPlanNotice(screen: .codeRepositorySettingsSheet)
                }
            } else if let error = state.loadError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if !state.hasLoaded || state.rules == nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else {
                switch state.rules {
                case .github(let protection)?:
                    buildGitHub(protection)
                case .gitlab(let branch)?:
                    buildGitLab(branch)
                case .azure?, nil:
                    EmptyView()
                }
                buildRemoveSection()
            }
        }
        .task { await viewModel.load() }
        .alert(CodeRepositorySettingsCopy.saveFailedTitle,
               isPresented: Binding(get: { removeError != nil }, set: { if !$0 { removeError = nil } }),
               presenting: removeError) { _ in
            Button(String(localized: "OK")) { removeError = nil }
        } message: { message in
            Text(message)
        }
    }

    private var title: String {
        if state.isNew { return CodeRepositorySettingsCopy.protectBranch }
        return CodeRepositorySettingsCopy.protectTitle(state.branchName)
    }

    // MARK: - GitHub

    @ViewBuilder
    private func buildGitHub(_ protection: GitHubBranchProtection) -> some View {
        Section(CodeRepositorySettingsCopy.pullRequestSection) {
            toggle(CodeRepositorySettingsCopy.requirePullRequest, icon: "arrow.triangle.pull", color: .green,
                   subtitle: CodeRepositorySettingsCopy.requirePullRequestHelp(protection.branch),
                   isOn: protection.requirePullRequest, id: "requirePullRequest") { $0.requirePullRequest = $1 }
            if protection.requirePullRequest {
                Stepper(value: binding(protection, \.requiredApprovals), in: GitHubBranchProtection.approvalRange) {
                    LabeledContent(CodeRepositorySettingsCopy.requiredApprovals, value: protection.requiredApprovals.formatted())
                }
                .accessibilityIdentifier("codeRepositorySettings.protection.approvals")
                Toggle(CodeRepositorySettingsCopy.dismissStaleReviews, isOn: binding(protection, \.dismissStaleReviews))
                    .accessibilityIdentifier("codeRepositorySettings.protection.dismissStale")
                Toggle(CodeRepositorySettingsCopy.requireCodeOwners, isOn: binding(protection, \.requireCodeOwnerReviews))
                    .accessibilityIdentifier("codeRepositorySettings.protection.codeOwners")
            }
        }
        Section {
            toggle(CodeRepositorySettingsCopy.requireStatusChecks, icon: "checkmark.circle", color: .blue,
                   isOn: protection.requireStatusChecks, id: "requireStatusChecks") { $0.requireStatusChecks = $1 }
            if protection.requireStatusChecks {
                Toggle(CodeRepositorySettingsCopy.requireUpToDate, isOn: binding(protection, \.requireUpToDate))
                    .accessibilityIdentifier("codeRepositorySettings.protection.upToDate")
                ForEach(protection.statusChecks, id: \.self) { check in
                    Text(verbatim: check)
                }
                .onDelete { offsets in
                    var copy = protection
                    copy.statusChecks.remove(atOffsets: offsets)
                    viewModel.update(.github(copy))
                }
                HStack {
                    TextField(CodeRepositorySettingsCopy.addCheck, text: $newCheck)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { addCheck(to: protection) }
                        .accessibilityIdentifier("codeRepositorySettings.protection.checkField")
                    Button { addCheck(to: protection) } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(newCheck.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel(CodeRepositorySettingsCopy.addCheck)
                }
            }
        } header: {
            Text(CodeRepositorySettingsCopy.checksSection)
        } footer: {
            if protection.requireStatusChecks {
                Text(CodeRepositorySettingsCopy.checksFooter)
            }
        }
        Section {
            toggle(CodeRepositorySettingsCopy.requireConversations, icon: "bubble.left.and.text.bubble.right", color: .teal,
                   isOn: protection.requireConversationResolution, id: "conversations") { $0.requireConversationResolution = $1 }
            toggle(CodeRepositorySettingsCopy.requireLinearHistory, icon: "point.topleft.down.to.point.bottomright.curvepath", color: .purple,
                   isOn: protection.requireLinearHistory, id: "linearHistory") { $0.requireLinearHistory = $1 }
            toggle(CodeRepositorySettingsCopy.allowForcePushes, icon: "bolt.fill", color: .orange,
                   isOn: protection.allowForcePushes, id: "forcePushes") { $0.allowForcePushes = $1 }
            toggle(CodeRepositorySettingsCopy.allowDeletions, icon: "trash", color: .red,
                   isOn: protection.allowDeletions, id: "deletions") { $0.allowDeletions = $1 }
            toggle(CodeRepositorySettingsCopy.enforceAdmins, icon: "lock.shield", color: .gray,
                   isOn: protection.enforceAdmins, id: "enforceAdmins") { $0.enforceAdmins = $1 }
        } header: {
            Text(CodeRepositorySettingsCopy.rulesSection)
        } footer: {
            Text(CodeRepositorySettingsCopy.protectionFooter)
        }
    }

    private func toggle(_ title: String, icon: String, color: Color, subtitle: String? = nil, isOn: Bool, id: String,
                        update: @escaping (inout GitHubBranchProtection, Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { value in
            guard case .github(var protection)? = state.rules else { return }
            update(&protection, value)
            viewModel.update(.github(protection))
        })) {
            StackRowLabel(icon: icon, iconColor: color, title: title, subtitle: subtitle)
        }
        .accessibilityIdentifier("codeRepositorySettings.protection.\(id)")
    }

    private func binding<Value>(_ protection: GitHubBranchProtection,
                                _ keyPath: WritableKeyPath<GitHubBranchProtection, Value>) -> Binding<Value> {
        Binding(get: { protection[keyPath: keyPath] }, set: { value in
            guard case .github(var current)? = state.rules else { return }
            current[keyPath: keyPath] = value
            viewModel.update(.github(current))
        })
    }

    private func addCheck(to protection: GitHubBranchProtection) {
        let check = newCheck.trimmingCharacters(in: .whitespaces)
        guard !check.isEmpty, case .github(var current)? = state.rules else { return }
        if !current.statusChecks.contains(check) { current.statusChecks.append(check) }
        viewModel.update(.github(current))
        newCheck = ""
    }

    // MARK: - GitLab

    @ViewBuilder
    private func buildGitLab(_ branch: GitLabProtectedBranch) -> some View {
        Section {
            if state.isNew {
                TextField(CodeRepositorySettingsCopy.branchOrWildcard, text: gitLabBinding(\.name))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("codeRepositorySettings.protection.name")
            } else {
                LabeledContent(CodeRepositorySettingsCopy.branch, value: branch.name)
            }
        } footer: {
            if state.isNew {
                Text(state.protectedNames.contains(branch.name.trimmingCharacters(in: .whitespaces))
                     ? CodeRepositorySettingsCopy.alreadyProtected : CodeRepositorySettingsCopy.wildcardFooter)
            }
        }
        Section {
            levelPicker(CodeRepositorySettingsCopy.allowedToMerge, selection: branch.mergeAccess, keyPath: \.mergeAccess, id: "merge")
            levelPicker(CodeRepositorySettingsCopy.allowedToPush, selection: branch.pushAccess, keyPath: \.pushAccess, id: "push")
            Toggle(CodeRepositorySettingsCopy.allowForcePush, isOn: gitLabBinding(\.allowForcePush))
                .accessibilityIdentifier("codeRepositorySettings.protection.forcePush")
        } footer: {
            Text(CodeRepositorySettingsCopy.gitLabProtectionFooter)
        }
    }

    private func levelPicker(_ title: String, selection: GitLabBranchAccessLevel,
                             keyPath: WritableKeyPath<GitLabProtectedBranch, GitLabBranchAccessLevel>, id: String) -> some View {
        Picker(title, selection: gitLabBinding(keyPath)) {
            // A level only an instance admin sets stays listed while chosen.
            ForEach(GitLabBranchAccessLevel.offered + (GitLabBranchAccessLevel.offered.contains(selection) ? [] : [selection]),
                    id: \.self) { level in
                Text(CodeRepositorySettingsCopy.branchAccess(level)).tag(level)
            }
        }
        .accessibilityIdentifier("codeRepositorySettings.protection.\(id)")
    }

    private func gitLabBinding<Value>(_ keyPath: WritableKeyPath<GitLabProtectedBranch, Value>) -> Binding<Value> {
        Binding(get: {
            guard case .gitlab(let branch)? = state.rules else { return GitLabProtectedBranch(name: "")[keyPath: keyPath] }
            return branch[keyPath: keyPath]
        }, set: { value in
            guard case .gitlab(var branch)? = state.rules else { return }
            branch[keyPath: keyPath] = value
            viewModel.update(.gitlab(branch))
        })
    }

    // MARK: - Remove

    @ViewBuilder
    private func buildRemoveSection() -> some View {
        if state.canRemove {
            Section {
                Button(role: .destructive) {
                    isConfirmingRemove = true
                } label: {
                    HStack {
                        Spacer()
                        if isRemoving {
                            ProgressView()
                        } else {
                            Text(CodeRepositorySettingsCopy.removeProtection(state.host))
                        }
                        Spacer()
                    }
                }
                .disabled(isRemoving)
                .accessibilityIdentifier("codeRepositorySettings.protection.remove")
                .confirmationDialog(CodeRepositorySettingsCopy.removeProtectionTitle(state.branchName), isPresented: $isConfirmingRemove,
                                    titleVisibility: .visible) {
                    Button(CodeRepositorySettingsCopy.removeProtection(state.host), role: .destructive) { remove() }
                    Button(CodeRepositorySettingsCopy.cancel, role: .cancel) {}
                } message: {
                    Text(CodeRepositorySettingsCopy.removeProtectionMessage)
                }
            }
        }
    }

    private func remove() {
        Task {
            isRemoving = true
            let result = await viewModel.remove()
            isRemoving = false
            switch result {
            case .saved, .blocked: dismiss()
            case .failed(let message): removeError = message
            }
        }
    }
}
