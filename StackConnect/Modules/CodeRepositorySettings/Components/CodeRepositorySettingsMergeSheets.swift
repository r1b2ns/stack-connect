import SwiftUI

// MARK: - GitHub merge methods

/// GitHub's allowed merge methods (at least one stays on) and the default
/// wording of squash and merge commits, saved together.
struct CodeGitHubMergeMethodsSheet: View {

    let initial: GitHubMergeOptions
    let onSave: (GitHubMergeOptions) async -> CodeRepositorySettingsSaveResult

    @State private var options = GitHubMergeOptions()
    @State private var hasAppeared = false
    @State private var refusedLast = false

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: CodeRepositorySettingsCopy.mergeMethods,
                                            canSave: options.hasAnyMethod && options.normalized() != initial.normalized(),
                                            identifier: "codeRepositorySettings.mergeSheet") {
            await onSave(options.normalized())
        } content: {
            Section {
                methodToggle(.mergeCommit, icon: "arrow.triangle.merge", color: .purple)
                methodToggle(.squash, icon: "square.stack.3d.down.right", color: .green)
                methodToggle(.rebase, icon: "arrow.triangle.branch", color: .blue)
            } header: {
                Text(CodeRepositorySettingsCopy.allowSection)
            } footer: {
                Text(CodeRepositorySettingsCopy.atLeastOneMethod)
                    .foregroundStyle(refusedLast ? .red : .secondary)
                    .accessibilityIdentifier("codeRepositorySettings.mergeSheet.guard")
            }
            if options.allowSquashMerge {
                Section(CodeRepositorySettingsCopy.squashTitleSection) {
                    choice(CodeRepositorySettingsCopy.pullRequestTitle, isSelected: options.squashTitle == .pullRequestTitle) {
                        options.squashTitle = .pullRequestTitle
                    }
                    choice(CodeRepositorySettingsCopy.commitOrPullRequestTitle, subtitle: CodeRepositorySettingsCopy.commitOrPullRequestTitleHelp,
                           isSelected: options.squashTitle == .commitOrPullRequestTitle) {
                        options.squashTitle = .commitOrPullRequestTitle
                    }
                }
                if options.squashTitle == .pullRequestTitle {
                    Section(CodeRepositorySettingsCopy.squashMessageSection) {
                        choice(CodeRepositorySettingsCopy.pullRequestDescription, isSelected: options.squashMessage == .pullRequestBody) {
                            options.squashMessage = .pullRequestBody
                        }
                        choice(CodeRepositorySettingsCopy.commitMessages, isSelected: options.squashMessage == .commitMessages) {
                            options.squashMessage = .commitMessages
                        }
                        choice(CodeRepositorySettingsCopy.blank, isSelected: options.squashMessage == .blank) {
                            options.squashMessage = .blank
                        }
                    }
                }
            }
            if options.allowMergeCommit {
                Section(CodeRepositorySettingsCopy.mergeTitleSection) {
                    choice(CodeRepositorySettingsCopy.pullRequestTitle, isSelected: options.mergeTitle == .pullRequestTitle) {
                        options.mergeTitle = .pullRequestTitle
                        if options.mergeMessage == .pullRequestTitle { options.mergeMessage = .pullRequestBody }
                    }
                    choice(CodeRepositorySettingsCopy.defaultMergeMessage, subtitle: CodeRepositorySettingsCopy.defaultMergeMessageHelp,
                           isSelected: options.mergeTitle == .mergeMessage) {
                        options.mergeTitle = .mergeMessage
                    }
                }
                if options.mergeTitle == .pullRequestTitle {
                    Section(CodeRepositorySettingsCopy.mergeMessageSection) {
                        choice(CodeRepositorySettingsCopy.pullRequestDescription, isSelected: options.mergeMessage == .pullRequestBody) {
                            options.mergeMessage = .pullRequestBody
                        }
                        choice(CodeRepositorySettingsCopy.blank, isSelected: options.mergeMessage == .blank) {
                            options.mergeMessage = .blank
                        }
                    }
                }
            }
        }
        .onAppear {
            guard !hasAppeared else { return }
            hasAppeared = true
            options = initial
        }
    }

    private func methodToggle(_ method: GitHubMergeMethodKind, icon: String, color: Color) -> some View {
        Toggle(isOn: Binding(get: { options.allows(method) }, set: { allowed in
            refusedLast = !options.set(method, allowed: allowed)
        })) {
            StackRowLabel(icon: icon, iconColor: color, title: CodeRepositorySettingsCopy.methodName(method),
                          subtitle: CodeRepositorySettingsCopy.methodHelp(method))
        }
        .accessibilityIdentifier("codeRepositorySettings.mergeSheet.\(method.rawValue)")
    }

    private func choice(_ title: String, subtitle: String? = nil, isSelected: Bool, action: @escaping () -> Void) -> some View {
        StackChoiceRow(title: title, subtitle: subtitle, isSelected: isSelected, action: action)
    }
}

// MARK: - Azure DevOps merge types

/// Azure DevOps' merge strategy policy on one branch: limit the merge
/// types, keeping at least one.
struct CodeAzureMergeTypesSheet: View {

    let initial: AzureBranchPolicies
    let onSave: (AzureBranchPolicies) async -> CodeRepositorySettingsSaveResult

    @State private var policies = AzureBranchPolicies(branch: "")
    @State private var hasAppeared = false
    @State private var refusedLast = false

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: CodeRepositorySettingsCopy.mergeStrategy,
                                            canSave: hasAppeared && policies != initial && (!policies.limitMergeTypes || policies.hasAnyMergeType),
                                            identifier: "codeRepositorySettings.mergeTypesSheet") {
            await onSave(policies)
        } content: {
            Section {
                Toggle(CodeRepositorySettingsCopy.limitMergeTypes, isOn: $policies.limitMergeTypes)
                    .accessibilityIdentifier("codeRepositorySettings.mergeTypesSheet.limit")
            } footer: {
                Text(CodeRepositorySettingsCopy.limitMergeTypesFooter(policies.branch))
            }
            if policies.limitMergeTypes {
                Section {
                    ForEach(AzureMergeType.allCases, id: \.self) { type in
                        Toggle(isOn: Binding(get: { policies.allows(type) }, set: { allowed in
                            refusedLast = !policies.set(type, allowed: allowed)
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(CodeRepositorySettingsCopy.mergeTypeName(type))
                                Text(CodeRepositorySettingsCopy.mergeTypeHelp(type))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("codeRepositorySettings.mergeTypesSheet.\(type.rawValue)")
                    }
                } footer: {
                    Text(CodeRepositorySettingsCopy.atLeastOneMergeType)
                        .foregroundStyle(refusedLast ? .red : .secondary)
                }
            }
        }
        .onAppear {
            guard !hasAppeared else { return }
            policies = initial
            hasAppeared = true
        }
    }
}

// MARK: - Visibility

/// Who can see the repository: the choice, what changes, and the name typed
/// to confirm.
struct CodeRepositoryVisibilitySheet: View {

    let host: CodeHostKind
    let name: String
    let current: CodeRepositoryVisibility
    let onSave: (CodeRepositoryVisibility) async -> CodeRepositorySettingsSaveResult

    @State private var selection: CodeRepositoryVisibility?
    @State private var confirmation = ""

    private var chosen: CodeRepositoryVisibility { selection ?? current }

    private var options: [CodeRepositoryVisibility] {
        switch host {
        case .gitlab:
            return [.private, .internal, .public]
        case .github, .azureDevOps:
            // Internal exists only for enterprise organizations: offered
            // when the repository already is.
            return current == .internal ? [.public, .private, .internal] : [.public, .private]
        }
    }

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: CodeRepositorySettingsCopy.visibility, saveTitle: CodeRepositorySettingsCopy.change,
                                            canSave: CodeRepositoryVisibilityConfirmation.canChange(from: current, to: chosen, name: name,
                                                                                                    typed: confirmation),
                                            identifier: "codeRepositorySettings.visibilitySheet") {
            await onSave(chosen)
        } content: {
            Section(CodeRepositorySettingsCopy.whoCanSee) {
                ForEach(options, id: \.self) { option in
                    StackChoiceRow(title: CodeRepositorySettingsCopy.visibilityName(option),
                                   subtitle: CodeRepositorySettingsCopy.visibilityHelp(option, host: host),
                                   isSelected: option == chosen) {
                        selection = option
                    }
                    .accessibilityIdentifier("codeRepositorySettings.visibility.\(option.rawValue)")
                }
            }
            if chosen != current {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(CodeRepositorySettingsCopy.makeVisibilityTitle(chosen))
                                .font(.headline)
                            Text(CodeRepositorySettingsCopy.visibilityWarning(chosen, host: host))
                                .font(.subheadline)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.red.opacity(0.12))
                    TextField(name, text: $confirmation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("codeRepositorySettings.visibility.confirmation")
                } footer: {
                    Text(CodeRepositorySettingsCopy.typeNameToConfirm(name))
                }
            }
        }
    }
}

/// The visibility change's rule: another visibility, and the repository's
/// name typed exactly.
enum CodeRepositoryVisibilityConfirmation {
    static func canChange(from current: CodeRepositoryVisibility, to chosen: CodeRepositoryVisibility, name: String,
                          typed: String) -> Bool {
        chosen != current && typed.trimmingCharacters(in: .whitespaces) == name
    }
}
