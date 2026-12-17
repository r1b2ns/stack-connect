import SwiftUI

/// Repository Settings on GitHub: General, Features, Pull Requests, Branch
/// Protection and Access & Security (the Danger Zone is shared).
struct CodeRepositorySettingsGitHubSections<ViewModel: CodeRepositorySettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let settings: CodeRepositorySettings
    let onOpen: (CodeRepositorySettingsSheet) -> Void

    private var state: CodeRepositorySettingsUiState { viewModel.uiState }
    private var mode: CodeRepositorySettingRowMode { state.rowMode }

    var body: some View {
        buildGeneralSection()
        buildFeaturesSection()
        buildPullRequestsSection()
        buildProtectionSection()
        buildSecuritySection()
    }

    // MARK: - General

    private func buildGeneralSection() -> some View {
        Section(CodeRepositorySettingsCopy.general) {
            CodeRepositorySettingsGeneralRows(settings: settings, mode: mode, state: state, onOpen: onOpen)
            flagRow(.template, icon: "square.on.square.dashed", color: .gray, title: CodeRepositorySettingsCopy.template)
        }
    }

    // MARK: - Features

    @ViewBuilder
    private func buildFeaturesSection() -> some View {
        Section {
            flagRow(.issues, icon: "smallcircle.filled.circle", color: .green, title: CodeRepositorySettingsCopy.issues)
            flagRow(.projects, icon: "square.split.2x2", color: .teal, title: CodeRepositorySettingsCopy.projects)
            flagRow(.wiki, icon: "book", color: .orange, title: CodeRepositorySettingsCopy.wiki)
            flagRow(.discussions, icon: "bubble.left.and.bubble.right", color: .blue, title: CodeRepositorySettingsCopy.discussions)
            flagRow(.forking, icon: "arrow.triangle.branch", color: .indigo, title: CodeRepositorySettingsCopy.allowForking)
            flagRow(.webCommitSignoff, icon: "checkmark.seal", color: .gray, title: CodeRepositorySettingsCopy.webSignoff)
        } header: {
            Text(CodeRepositorySettingsCopy.features)
        } footer: {
            if settings.flags[.forking] != nil {
                Text(CodeRepositorySettingsCopy.forkingFooter)
            }
        }
    }

    // MARK: - Pull requests

    private func buildPullRequestsSection() -> some View {
        Section(CodeRepositorySettingsCopy.pullRequests) {
            if let merge = settings.github?.merge {
                CodeRepositorySettingNavigationRow(icon: "arrow.triangle.merge", iconColor: .purple, title: CodeRepositorySettingsCopy.mergeMethods,
                                                   value: CodeRepositorySettingsCopy.methodsSummary(merge), mode: mode,
                                                   isSaving: state.isSaving("merge_methods"), identifier: "codeRepositorySettings.mergeMethods") {
                    onOpen(.mergeMethods)
                }
            }
            flagRow(.autoMerge, icon: "bolt.fill", color: .yellow, title: CodeRepositorySettingsCopy.autoMerge)
            flagRow(.deleteBranchOnMerge, icon: "trash", color: .red, title: CodeRepositorySettingsCopy.deleteBranchOnMerge)
            flagRow(.suggestUpdateBranch, icon: "arrow.clockwise", color: .blue, title: CodeRepositorySettingsCopy.suggestUpdateBranch)
        }
    }

    // MARK: - Branch protection

    @ViewBuilder
    private func buildProtectionSection() -> some View {
        let rulesets = settings.github?.activeRulesets.flatMap { count in
            CodeHostKind.github.rulesetsWebURL(of: state.repository).map { (count, $0) }
        }
        if settings.github?.protectionNeedsPaidPlan == true {
            // A plan limit: explain it with a way out, keep the rest editable.
            Section(CodeRepositorySettingsCopy.branchProtection) {
                CodeGitHubPlanNotice(screen: .codeRepositorySettings)
            }
        } else if settings.defaultBranch != nil || rulesets != nil {
            Section {
                if let branch = settings.defaultBranch {
                    let protection = settings.github?.defaultBranchProtection
                    CodeRepositorySettingNavigationRow(
                        icon: protection == nil ? "shield.slash" : "checkmark.shield", iconColor: protection == nil ? .gray : .green,
                        title: branch,
                        subtitle: protection.map(CodeRepositorySettingsCopy.protectionSummary) ?? CodeRepositorySettingsCopy.notProtected,
                        mode: mode, identifier: "codeRepositorySettings.protection"
                    ) {
                        onOpen(.protection(branch: branch))
                    }
                }
                if let (count, url) = rulesets {
                    CodeRepositorySettingsRulesetsRow(count: count, url: url)
                }
            } header: {
                Text(CodeRepositorySettingsCopy.branchProtection)
            } footer: {
                if rulesets != nil {
                    Text(CodeRepositorySettingsCopy.rulesetsFooter)
                }
            }
        }
    }

    // MARK: - Access & security

    @ViewBuilder
    private func buildSecuritySection() -> some View {
        let flags: [CodeRepositorySettingFlag] = [.dependabotAlerts, .secretScanning, .pushProtection]
        if flags.contains(where: { settings.flags[$0] != nil }) {
            Section(CodeRepositorySettingsCopy.accessAndSecurity) {
                flagRow(.dependabotAlerts, icon: "exclamationmark.triangle", color: .orange, title: CodeRepositorySettingsCopy.dependabotAlerts)
                flagRow(.secretScanning, icon: "key.viewfinder", color: .pink, title: CodeRepositorySettingsCopy.secretScanning)
                flagRow(.pushProtection, icon: "lock.shield", color: .pink, title: CodeRepositorySettingsCopy.pushProtection,
                        subtitle: CodeRepositorySettingsCopy.pushProtectionHelp)
            }
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func flagRow(_ flag: CodeRepositorySettingFlag, icon: String, color: Color, title: String,
                         subtitle: String? = nil) -> some View {
        if let isOn = settings.flags[flag] {
            CodeRepositorySettingToggleRow(icon: icon, iconColor: color, title: title, subtitle: subtitle, isOn: isOn, mode: mode,
                                           state: state.saveState(flag.rawValue),
                                           identifier: "codeRepositorySettings.\(flag.rawValue)") { value in
                Task { await viewModel.change(.flag(flag, value)) }
            }
        }
    }
}

/// GitHub's active rulesets: shown, edited on the web.
struct CodeRepositorySettingsRulesetsRow: View {
    let count: Int
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        StackTrackedButton(.openRepositorySettingsOnWeb, on: .codeRepositorySettings) {
            openURL(url)
        } label: {
            StackListRow(icon: "list.bullet.rectangle", iconColor: .gray, title: CodeRepositorySettingsCopy.rulesets,
                         value: CodeRepositorySettingsCopy.activeCount(count), opensExternally: true, valueLayout: .adaptive)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeRepositorySettings.rulesets")
    }
}

/// Name, description, website, topics and default branch: rows that open a
/// sheet, only those the host has.
struct CodeRepositorySettingsGeneralRows: View {
    let settings: CodeRepositorySettings
    let mode: CodeRepositorySettingRowMode
    let state: CodeRepositorySettingsUiState
    let onOpen: (CodeRepositorySettingsSheet) -> Void

    var body: some View {
        textRow(.name, icon: "pencil", value: settings.name)
        if let description = settings.description {
            textRow(.description, icon: "text.alignleft",
                    value: description.isEmpty ? CodeRepositorySettingsCopy.none : description)
        }
        if settings.host == .github {
            textRow(.homepage, icon: "globe", value: CodeRepositorySettingsTextField.displayHomepage(settings.homepage))
        }
        if let topics = settings.topics {
            CodeRepositorySettingNavigationRow(icon: "tag", iconColor: .blue, title: CodeRepositorySettingsCopy.topics,
                                               value: CodeRepositorySettingsCopy.topicsSummary(topics), mode: mode,
                                               isSaving: state.isSaving("topics"), identifier: "codeRepositorySettings.topics") {
                onOpen(.topics)
            }
        }
        CodeRepositorySettingNavigationRow(icon: "arrow.triangle.branch", iconColor: .purple, title: CodeRepositorySettingsCopy.defaultBranch,
                                           value: settings.defaultBranch, mode: mode(needing: .editPolicies), isSaving: state.isSaving("default_branch"),
                                           identifier: "codeRepositorySettings.defaultBranch") {
            onOpen(.defaultBranch)
        }
    }

    /// A row that needs `permission` (Azure DevOps): text with a lock when
    /// the person lacks it.
    private func mode(needing permission: CodeRepositorySettingsPermission) -> CodeRepositorySettingRowMode {
        state.deniedPermissions.contains(permission) ? .text : mode
    }

    private func textRow(_ field: CodeRepositorySettingsTextField, icon: String, value: String?) -> some View {
        let mode = field.change("").requiredPermission.map(mode(needing:)) ?? mode
        return CodeRepositorySettingNavigationRow(icon: icon, iconColor: .blue, title: field.title, value: value, mode: mode,
                                           isSaving: state.isSaving(field.change("").rowKey),
                                           identifier: "codeRepositorySettings.\(field.rawValue)") {
            onOpen(.text(field))
        }
    }
}
