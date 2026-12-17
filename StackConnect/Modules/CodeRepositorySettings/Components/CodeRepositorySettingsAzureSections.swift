import SwiftUI

/// Repository Settings on Azure DevOps: General (name, default branch),
/// the chosen branch's policies (saved as they change) and the
/// repository-wide policies (the Danger Zone is shared).
struct CodeRepositorySettingsAzureSections<ViewModel: CodeRepositorySettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let settings: CodeRepositorySettings
    let onOpen: (CodeRepositorySettingsSheet) -> Void

    private var state: CodeRepositorySettingsUiState { viewModel.uiState }
    private var mode: CodeRepositorySettingRowMode { state.rowMode }
    /// Branch and repository-wide policies need "Edit policies".
    private var policyMode: CodeRepositorySettingRowMode { state.rowMode(needing: .editPolicies) }

    var body: some View {
        Section {
            CodeRepositorySettingsGeneralRows(settings: settings, mode: mode, state: state, onOpen: onOpen)
        } header: {
            Text(CodeRepositorySettingsCopy.general)
        } footer: {
            Text(CodeRepositorySettingsCopy.azureGeneralFooter)
        }
        buildPoliciesSection()
        buildRepositorySection()
    }

    // MARK: - Branch policies

    private func buildPoliciesSection() -> some View {
        Section {
            buildBranchPicker()
            if let policies = state.azurePolicies {
                buildPolicyRows(policies)
            } else if let error = state.policiesError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("codeRepositorySettings.policiesError")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("codeRepositorySettings.policiesLoading")
            }
        } header: {
            Text(CodeRepositorySettingsCopy.branchPolicies)
        } footer: {
            Text(CodeRepositorySettingsCopy.branchPoliciesFooter)
        }
    }

    /// The branch whose policies show: reading another branch is allowed in
    /// every state.
    private func buildBranchPicker() -> some View {
        Picker(selection: Binding(get: { state.policyBranch ?? settings.defaultBranch ?? "" },
                                  set: { branch in Task { await viewModel.selectPolicyBranch(branch) } })) {
            ForEach(state.policyBranchOptions, id: \.self) { branch in
                Text(verbatim: branch).tag(branch)
            }
        } label: {
            StackRowLabel(icon: "arrow.triangle.branch", iconColor: .purple, title: CodeRepositorySettingsCopy.branch)
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("codeRepositorySettings.policyBranch")
    }

    @ViewBuilder
    private func buildPolicyRows(_ policies: AzureBranchPolicies) -> some View {
        policyToggle(CodeRepositorySettingsRowKey.azureMinimumReviewers, icon: "person.2", color: .blue,
                     title: CodeRepositorySettingsCopy.minimumReviewers, isOn: policies.requireMinimumReviewers) { policies, isOn in
            policies.requireMinimumReviewers = isOn
        }
        if policies.requireMinimumReviewers {
            CodeRepositorySettingStepperRow(title: CodeRepositorySettingsCopy.reviewers, value: policies.minimumReviewers,
                                            range: AzureBranchPolicies.reviewerRange, mode: policyMode,
                                            state: state.saveState(CodeRepositorySettingsRowKey.azureReviewerCount),
                                            identifier: "codeRepositorySettings.reviewerCount") { count in
                var changed = policies
                changed.minimumReviewers = count
                Task { await viewModel.changePolicies(changed, key: CodeRepositorySettingsRowKey.azureReviewerCount) }
            }
            policyToggle(CodeRepositorySettingsRowKey.azureCreatorVote, icon: "person.crop.circle.badge.checkmark", color: .gray,
                         title: CodeRepositorySettingsCopy.creatorVoteCounts, isOn: policies.creatorVoteCounts) { policies, isOn in
                policies.creatorVoteCounts = isOn
            }
            policyToggle(CodeRepositorySettingsRowKey.azureResetOnPush, icon: "arrow.counterclockwise", color: .gray,
                         title: CodeRepositorySettingsCopy.resetOnSourcePush, isOn: policies.resetOnSourcePush) { policies, isOn in
                policies.resetOnSourcePush = isOn
            }
        }
        policyToggle(CodeRepositorySettingsRowKey.azureWorkItems, icon: "link", color: .teal,
                     title: CodeRepositorySettingsCopy.linkedWorkItems, isOn: policies.requireLinkedWorkItems) { policies, isOn in
            policies.requireLinkedWorkItems = isOn
        }
        policyToggle(CodeRepositorySettingsRowKey.azureComments, icon: "bubble.left.and.text.bubble.right", color: .teal,
                     title: CodeRepositorySettingsCopy.commentResolution, isOn: policies.requireCommentResolution) { policies, isOn in
            policies.requireCommentResolution = isOn
        }
        CodeRepositorySettingNavigationRow(icon: "arrow.triangle.merge", iconColor: .purple, title: CodeRepositorySettingsCopy.mergeStrategy,
                                           value: CodeRepositorySettingsCopy.mergeTypesSummary(policies), mode: policyMode,
                                           isSaving: state.isSaving(CodeRepositorySettingsRowKey.azureMergeTypes),
                                           identifier: "codeRepositorySettings.mergeStrategy") {
            onOpen(.azureMergeTypes)
        }
        ForEach(policies.builds) { build in
            policyToggle(CodeRepositorySettingsRowKey.azureBuild(build.id), icon: "play.circle", color: .blue,
                         title: build.displayName ?? CodeRepositorySettingsCopy.buildValidation,
                         subtitle: CodeRepositorySettingsCopy.buildSummary(build), isOn: build.isEnabled) { policies, isOn in
                guard let index = policies.builds.firstIndex(where: { $0.id == build.id }) else { return }
                policies.builds[index].isEnabled = isOn
            }
        }
    }

    private func policyToggle(_ key: String, icon: String, color: Color, title: String, subtitle: String? = nil, isOn: Bool,
                              update: @escaping (inout AzureBranchPolicies, Bool) -> Void) -> some View {
        CodeRepositorySettingToggleRow(icon: icon, iconColor: color, title: title, subtitle: subtitle, isOn: isOn, mode: policyMode,
                                       state: state.saveState(key), identifier: "codeRepositorySettings.\(key)") { value in
            guard var policies = state.azurePolicies else { return }
            update(&policies, value)
            Task { await viewModel.changePolicies(policies, key: key) }
        }
    }

    // MARK: - Repository

    @ViewBuilder
    private func buildRepositorySection() -> some View {
        Section(CodeRepositorySettingsCopy.repositorySection) {
            if let isOn = settings.flags[.caseEnforcement] {
                CodeRepositorySettingToggleRow(icon: "textformat", iconColor: .gray, title: CodeRepositorySettingsCopy.caseEnforcement,
                                               isOn: isOn, mode: policyMode, state: state.saveState(CodeRepositorySettingFlag.caseEnforcement.rawValue),
                                               identifier: "codeRepositorySettings.caseEnforcement") { value in
                    Task { await viewModel.change(.flag(.caseEnforcement, value)) }
                }
            }
            StackListRow(icon: "doc", iconColor: .gray, title: CodeRepositorySettingsCopy.maximumFileSize,
                         value: CodeRepositorySettingsCopy.fileSize(settings.azure?.maximumFileSize), accessory: StackListRow.Accessory.none,
                         valueLayout: .adaptive)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("codeRepositorySettings.maximumFileSize")
        }
    }
}
