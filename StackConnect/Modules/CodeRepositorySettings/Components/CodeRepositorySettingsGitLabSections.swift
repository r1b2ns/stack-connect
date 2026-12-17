import SwiftUI

/// Repository Settings on GitLab: General, Features (three access levels
/// each), Merge Requests and Approvals (the Danger Zone is shared).
struct CodeRepositorySettingsGitLabSections<ViewModel: CodeRepositorySettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let settings: CodeRepositorySettings
    let onOpen: (CodeRepositorySettingsSheet) -> Void

    @Environment(\.openURL) private var openURL

    private var state: CodeRepositorySettingsUiState { viewModel.uiState }
    private var mode: CodeRepositorySettingRowMode { state.rowMode }
    private var gitlab: GitLabRepositorySettings? { settings.gitlab }

    var body: some View {
        Section(CodeRepositorySettingsCopy.general) {
            CodeRepositorySettingsGeneralRows(settings: settings, mode: mode, state: state, onOpen: onOpen)
        }
        buildFeaturesSection()
        buildMergeRequestsSection()
        buildProtectedBranchesSection()
        buildApprovalsSection()
    }

    // MARK: - Protected branches

    @ViewBuilder
    private func buildProtectedBranchesSection() -> some View {
        if let gitlab {
            Section(CodeRepositorySettingsCopy.protectedBranches) {
                ForEach(gitlab.protectedBranches) { branch in
                    CodeRepositorySettingNavigationRow(icon: "checkmark.shield", iconColor: .green, title: branch.name,
                                                       subtitle: CodeRepositorySettingsCopy.protectedBranchSummary(branch), mode: mode,
                                                       identifier: "codeRepositorySettings.protected.\(branch.name)") {
                        onOpen(.protection(branch: branch.name))
                    }
                }
                if mode == .edit {
                    StackTrackedButton(.repositorySettingRow, on: .codeRepositorySettings) {
                        onOpen(.newProtectedBranch)
                    } label: {
                        Label(CodeRepositorySettingsCopy.protectBranch, systemImage: "plus")
                    }
                    .accessibilityIdentifier("codeRepositorySettings.protectBranch")
                }
            }
        }
    }

    // MARK: - Features

    @ViewBuilder
    private func buildFeaturesSection() -> some View {
        if let gitlab, !gitlab.features.isEmpty {
            Section {
                ForEach(GitLabFeature.allCases.filter { gitlab.features[$0] != nil }, id: \.self) { feature in
                    buildAccessRow(feature, level: gitlab.features[feature] ?? .enabled)
                }
            } header: {
                Text(CodeRepositorySettingsCopy.features)
            } footer: {
                Text(CodeRepositorySettingsCopy.featuresFooterGitLab)
            }
        }
    }

    private func buildAccessRow(_ feature: GitLabFeature, level: GitLabAccessLevel) -> some View {
        let change = CodeRepositorySettingChange.gitLabAccess(feature, level)
        return CodeRepositorySettingPickerRow(
            icon: feature.icon, iconColor: feature.color, title: CodeRepositorySettingsCopy.feature(feature), selection: level,
            options: GitLabAccessLevel.allCases.map { ($0, CodeRepositorySettingsCopy.accessLevel($0)) },
            mode: mode, state: state.saveState(change.rowKey), identifier: "codeRepositorySettings.access.\(feature.rawValue)"
        ) { value in
            Task { await viewModel.change(.gitLabAccess(feature, value)) }
        }
    }

    // MARK: - Merge requests

    @ViewBuilder
    private func buildMergeRequestsSection() -> some View {
        if let gitlab {
            Section(CodeRepositorySettingsCopy.mergeRequests) {
                CodeRepositorySettingPickerRow(
                    icon: "arrow.triangle.merge", iconColor: .purple, title: CodeRepositorySettingsCopy.mergeMethod,
                    selection: gitlab.mergeMethod,
                    options: GitLabMergeMethod.allCases.map { ($0, CodeRepositorySettingsCopy.mergeMethodName($0)) },
                    mode: mode, state: state.saveState(CodeRepositorySettingChange.gitLabMergeMethod(.merge).rowKey),
                    identifier: "codeRepositorySettings.mergeMethod"
                ) { value in
                    Task { await viewModel.change(.gitLabMergeMethod(value)) }
                }
                CodeRepositorySettingPickerRow(
                    icon: "square.stack.3d.down.right", iconColor: .green, title: CodeRepositorySettingsCopy.squash,
                    selection: gitlab.squashOption,
                    options: GitLabSquashOption.allCases.map { ($0, CodeRepositorySettingsCopy.squashName($0)) },
                    mode: mode, state: state.saveState(CodeRepositorySettingChange.gitLabSquash(.never).rowKey),
                    identifier: "codeRepositorySettings.squash"
                ) { value in
                    Task { await viewModel.change(.gitLabSquash(value)) }
                }
                flagRow(.pipelineMustSucceed, icon: "play.circle", color: .blue, title: CodeRepositorySettingsCopy.pipelineMustSucceed)
                flagRow(.skippedPipelineSucceeds, icon: "forward.end", color: .gray, title: CodeRepositorySettingsCopy.skippedPipelineSucceeds)
                flagRow(.allThreadsResolved, icon: "bubble.left.and.text.bubble.right", color: .teal,
                        title: CodeRepositorySettingsCopy.allThreadsResolved)
                flagRow(.removeSourceBranch, icon: "trash", color: .red, title: CodeRepositorySettingsCopy.removeSourceBranch)
                flagRow(.autocloseIssues, icon: "smallcircle.filled.circle", color: .green, title: CodeRepositorySettingsCopy.autocloseIssues)
            }
        }
    }

    // MARK: - Approvals

    @ViewBuilder
    private func buildApprovalsSection() -> some View {
        if let gitlab {
            switch gitlab.approvals {
            case .premiumOnly:
                Section {
                    StackListRow(icon: "person.2", iconColor: .gray, title: CodeRepositorySettingsCopy.approvalRules,
                                 value: CodeRepositorySettingsCopy.premium, accessory: .locked, valueLayout: .adaptive)
                        .disabled(true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("codeRepositorySettings.approvals")
                } header: {
                    Text(CodeRepositorySettingsCopy.approvals)
                } footer: {
                    Text(CodeRepositorySettingsCopy.approvalsFooter)
                }
            case .available(let rules):
                Section(CodeRepositorySettingsCopy.approvals) {
                    StackTrackedButton(.openRepositorySettingsOnWeb, on: .codeRepositorySettings) {
                        if let url = CodeHostKind.gitlab.settingsWebURL(of: state.repository) { openURL(url) }
                    } label: {
                        StackListRow(icon: "person.2", iconColor: .blue, title: CodeRepositorySettingsCopy.approvalRules,
                                     value: CodeRepositorySettingsCopy.rulesCount(rules), opensExternally: true, valueLayout: .adaptive)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("codeRepositorySettings.approvals")
                }
            }
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func flagRow(_ flag: CodeRepositorySettingFlag, icon: String, color: Color, title: String) -> some View {
        if let isOn = settings.flags[flag] {
            CodeRepositorySettingToggleRow(icon: icon, iconColor: color, title: title, isOn: isOn, mode: mode,
                                           state: state.saveState(flag.rawValue),
                                           identifier: "codeRepositorySettings.\(flag.rawValue)") { value in
                Task { await viewModel.change(.flag(flag, value)) }
            }
        }
    }
}

private extension GitLabFeature {
    var icon: String {
        switch self {
        case .issues:            return "smallcircle.filled.circle"
        case .mergeRequests:     return "arrow.triangle.pull"
        case .wiki:              return "book"
        case .builds:            return "play.circle"
        case .containerRegistry: return "shippingbox"
        case .packageRegistry:   return "archivebox"
        }
    }

    var color: Color {
        switch self {
        case .issues:            return .green
        case .mergeRequests:     return .orange
        case .wiki:              return .orange
        case .builds:            return .blue
        case .containerRegistry: return .teal
        case .packageRegistry:   return .indigo
        }
    }
}
