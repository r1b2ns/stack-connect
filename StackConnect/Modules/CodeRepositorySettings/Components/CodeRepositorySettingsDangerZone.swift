import SwiftUI

/// The Danger Zone of every host: archive / unarchive (GitHub, GitLab;
/// Owner only on GitLab) or disable / enable (Azure DevOps), after a
/// confirmation. Transferring and deleting stay on the web (the footer).
struct CodeRepositorySettingsDangerZone<ViewModel: CodeRepositorySettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let settings: CodeRepositorySettings
    let onOpen: (CodeRepositorySettingsSheet) -> Void

    @State private var isConfirmingArchive = false

    private var state: CodeRepositorySettingsUiState { viewModel.uiState }
    private var host: CodeHostKind { settings.host }
    private var isSavingArchive: Bool { state.isSaving(CodeRepositorySettingChange.archived(true).rowKey) }

    var body: some View {
        Section {
            if let visibility = settings.visibility, host != .azureDevOps {
                CodeRepositorySettingNavigationRow(icon: visibility == .public ? "eye" : "eye.slash", iconColor: .red,
                                                   title: CodeRepositorySettingsCopy.visibility,
                                                   value: CodeRepositorySettingsCopy.visibilityName(visibility), mode: state.rowMode,
                                                   isSaving: state.isSaving("visibility"), identifier: "codeRepositorySettings.visibility") {
                    onOpen(.visibility)
                }
            }
            buildArchiveRow()
        } header: {
            Text(CodeRepositorySettingsCopy.dangerZone)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if host == .gitlab, !settings.canArchive, !state.showsValuesAsText {
                    Text(CodeRepositorySettingsCopy.archiveOwnerOnly(role: settings.roleName ?? GitLabRole.name(settings.gitlab?.accessLevel ?? 0)))
                        .accessibilityIdentifier("codeRepositorySettings.archiveOwnerOnly")
                }
                Text(CodeRepositorySettingsCopy.dangerFooter(host))
            }
        }
    }

    private func buildArchiveRow() -> some View {
        let title = CodeRepositorySettingsCopy.archive(host, isArchived: settings.isArchived)
        let tint: Color = settings.isArchived ? .accentColor : .red
        return StackTrackedButton(.repositorySettingRow, on: .codeRepositorySettings) {
            isConfirmingArchive = true
        } label: {
            HStack(spacing: 12) {
                Label(title, systemImage: archiveIcon)
                    .foregroundStyle(state.canToggleArchive ? tint : .secondary)
                Spacer(minLength: 8)
                if isSavingArchive {
                    ProgressView()
                        .controlSize(.small)
                } else if !state.canToggleArchive {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(!state.canToggleArchive || isSavingArchive)
        .accessibilityIdentifier("codeRepositorySettings.archive")
        .confirmationDialog(CodeRepositorySettingsCopy.archiveConfirmTitle(host, isArchived: settings.isArchived),
                            isPresented: $isConfirmingArchive, titleVisibility: .visible) {
            Button(title, role: settings.isArchived ? nil : .destructive) {
                Task { await viewModel.toggleArchive() }
            }
            .accessibilityIdentifier("codeRepositorySettings.archiveConfirm")
            Button(CodeRepositorySettingsCopy.cancel, role: .cancel) {}
        } message: {
            Text(CodeRepositorySettingsCopy.archiveConfirmMessage(host, isArchived: settings.isArchived))
        }
    }

    private var archiveIcon: String {
        switch (host, settings.isArchived) {
        case (.azureDevOps, false): return "lock"
        case (.azureDevOps, true):  return "lock.open"
        case (_, false):            return "archivebox"
        case (_, true):             return "arrow.up.bin"
        }
    }
}
