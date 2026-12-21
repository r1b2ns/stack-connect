import SwiftUI

// MARK: - Factory

@MainActor
struct BackupViewFactory {
    /// The Backup screen of `route`, pushed on the enclosing Home stack.
    static func build(route: BackupRoute) -> some View {
        BackupEntry(route: route)
    }
}

// MARK: - Entry

private struct BackupEntry: View {
    let route: BackupRoute
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        switch route {
        case .export:
            BackupExportEntry(homeCoordinator: homeCoordinator)
        }
    }
}

/// Owns the export's ViewModel and coordinator.
private struct BackupExportEntry: View {
    @StateObject private var viewModel = BackupExportViewModel()
    @StateObject private var coordinator: BackupCoordinator

    init(homeCoordinator: HomeCoordinator) {
        _coordinator = StateObject(wrappedValue: BackupCoordinator { [weak homeCoordinator] account in
            homeCoordinator?.navigateToAccountDetail(account)
        })
    }

    var body: some View {
        BackupExportView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Backup › Export backup (plan `full-backup.md` §5.2): what goes
/// in the file and its password, then the file created and shared.
struct BackupExportView<ViewModel: BackupExportViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: BackupCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "backup.export.title", defaultValue: "Export Backup", comment: "Backup export: screen title, and the Settings › Backup row that opens it."))
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(.backupExport)
            .task { await viewModel.load() }
            .onDisappear { viewModel.discardFile() }
            .alert(
                alertTitle,
                isPresented: Binding(
                    get: { viewModel.uiState.alert != nil },
                    set: { if !$0 { viewModel.dismissAlert() } }
                ),
                presenting: viewModel.uiState.alert
            ) { alert in
                buildAlertActions(alert)
            } message: { alert in
                Text(alertMessage(alert))
            }
            .stackShareSheet(
                item: $viewModel.uiState.shareRequest,
                activityItems: { [$0.fileURL] },
                onCompletion: { viewModel.shareFinished(completed: $0) }
            )
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch viewModel.uiState.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .exporting:
            if let progress = viewModel.uiState.progress {
                BackupProgressView(state: progress, identifier: "backup.export.progress")
                    .trackScreen(.backupExportProgress)
            } else {
                buildForm()
            }
        case .form:
            buildForm()
        case .done(let done):
            BackupExportDoneView(
                done: done,
                shareState: viewModel.uiState.shareState,
                onShare: { viewModel.shareAgain() },
                onDone: {
                    viewModel.finish()
                    dismiss()
                }
            )
        }
    }

    // MARK: Form

    private func buildForm() -> some View {
        List {
            Section {
                Text(String(localized: "backup.export.intro", defaultValue: "One encrypted file with your accounts, projects and settings. Open it on your new iPhone to bring everything back.", comment: "Backup export: introduction at the top of the screen."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            buildAccountsSection()
            buildDataSection()
            buildProtectionSection()
            buildExportButton()
        }
        .disabled(viewModel.uiState.phase == .exporting)
    }

    private func buildAccountsSection() -> some View {
        Section {
            if viewModel.uiState.accounts.isEmpty {
                Text(String(localized: "backup.export.accounts.empty", defaultValue: "No accounts on this iPhone.", comment: "Backup export: the Accounts list when there is no account."))
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.uiState.accounts) { row in
                Button {
                    viewModel.toggleAccount(id: row.id)
                } label: {
                    StackSelectableRow(title: row.account.name, subtitle: row.subtitle, isSelected: row.isSelected) {
                        StackIconTile(systemName: row.account.providerType.iconName, color: row.account.providerType.color)
                    }
                }
                .accessibilityIdentifier("backup.export.account")
            }
        } header: {
            HStack {
                Text(String(localized: "backup.export.accounts.header", defaultValue: "Accounts · \(viewModel.uiState.selectedAccountCount) of \(viewModel.uiState.accounts.count)",
                            comment: "Backup export: header of the accounts list; the arguments are how many are selected and how many there are."))
                Spacer()
                if !viewModel.uiState.accounts.isEmpty {
                    buildSelectAllButton()
                }
            }
        } footer: {
            Text(String(localized: "backup.export.accounts.footer", defaultValue: "Each account goes with its keys and settings. Accounts signed in with an Apple ID or a Google account go without the session: sign in again on the new iPhone.", comment: "Backup export: footer of the accounts list."))
        }
    }

    private func buildSelectAllButton() -> some View {
        Button {
            if viewModel.uiState.allAccountsSelected {
                viewModel.deselectAllAccounts()
            } else {
                viewModel.selectAllAccounts()
            }
        } label: {
            Text(viewModel.uiState.allAccountsSelected
                 ? String(localized: "backup.export.deselectAll", defaultValue: "Deselect All", comment: "Backup export: clears every account of the list.")
                 : String(localized: "backup.export.selectAll", defaultValue: "Select All", comment: "Backup export: selects every account of the list."))
                .font(.footnote.weight(.semibold))
                .textCase(nil)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("backup.export.selectAll")
    }

    private func buildDataSection() -> some View {
        Section {
            ForEach(BackupExportDataItem.allCases) { item in
                Button {
                    viewModel.toggleDataItem(item)
                } label: {
                    StackSelectableRow(title: item.title, subtitle: item.summary, isSelected: viewModel.uiState.selectedData.contains(item)) {
                        StackIconTile(systemName: item.systemImage, color: Self.color(of: item))
                    }
                }
                .accessibilityIdentifier("backup.export.data.\(item.rawValue)")
            }
            if let profile = viewModel.uiState.profile {
                BackupProfileRow(
                    profile: profile,
                    subtitle: String(localized: "backup.export.profile.summary", defaultValue: "Always included in the backup",
                                     comment: "Backup export: caption of the read-only profile line; the profile goes in every backup.")
                )
                .accessibilityIdentifier("backup.export.profile")
            }
        } header: {
            Text(String(localized: "backup.export.data.header", defaultValue: "Data and Settings", comment: "Backup export: header of the data sections list."))
        } footer: {
            Text(String(localized: "backup.export.data.footer", defaultValue: "Not included: your StackConnect subscription (use Restore Purchases on the new iPhone), this iPhone's notification registration and cached data, which syncs again.", comment: "Backup export: footer of the data list, what never goes in a backup."))
        }
    }

    @ViewBuilder
    private func buildProtectionSection() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { viewModel.uiState.protectWithPassword },
                set: { viewModel.setPasswordProtection($0) }
            )) {
                Text(String(localized: "backup.export.protect", defaultValue: "Protect with Password", comment: "Backup export: switch that encrypts the file with a password."))
            }
            .accessibilityIdentifier("backup.export.protect")

            if viewModel.uiState.protectWithPassword {
                buildPasswordRows()
            } else {
                StackAlertCard(
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .orange,
                    title: String(localized: "backup.export.noPassword.title", defaultValue: "No password", comment: "Backup export: title of the warning shown when the file has no password."),
                    message: String(localized: "backup.export.noPassword.message", defaultValue: "Anyone with StackConnect and this file can open your accounts' keys. Keep the file somewhere only you can reach.", comment: "Backup export: warning shown when the file has no password."),
                    identifier: "backup.export.noPasswordWarning"
                )
            }
        } header: {
            Text(String(localized: "backup.export.protection.header", defaultValue: "Protection", comment: "Backup export: header of the password section."))
        } footer: {
            if viewModel.uiState.protectWithPassword {
                Text(String(localized: "backup.export.protection.footer", defaultValue: "You will need this password to import the backup. It can't be recovered.", comment: "Backup export: footer of the password section."))
            }
        }
    }

    @ViewBuilder
    private func buildPasswordRows() -> some View {
        StackRevealableSecureField(
            title: String(localized: "Password"),
            text: $viewModel.uiState.password,
            trackingScreen: .backupExport,
            revealButton: .togglePasswordVisibility,
            showLabel: String(localized: "Show password"),
            hideLabel: String(localized: "Hide password"),
            identifier: "backup.export.password"
        )
        StackRevealableSecureField(
            title: String(localized: "Confirm Password"),
            text: $viewModel.uiState.confirmPassword,
            trackingScreen: .backupExport,
            revealButton: .togglePasswordVisibility,
            showLabel: String(localized: "Show password"),
            hideLabel: String(localized: "Hide password"),
            identifier: "backup.export.confirmPassword"
        )
        StackPasswordStrengthMeter(strength: viewModel.uiState.passwordStrength)
        if viewModel.uiState.passwordsMismatch {
            Text(String(localized: "backup.export.passwordsMismatch", defaultValue: "Passwords don't match", comment: "Backup export: inline error under the password fields."))
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityIdentifier("backup.export.passwordsMismatch")
        }
        Button {
            viewModel.generatePassword()
        } label: {
            Label(String(localized: "Generate strong password"), systemImage: "wand.and.stars")
        }
        .accessibilityIdentifier("backup.export.generatePassword")
        if let generated = viewModel.uiState.generatedPassword {
            HStack {
                Text(generated)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer()
                CopyButton(text: generated, accessibilityLabel: String(localized: "Copy password")) {
                    viewModel.didCopyPassword()
                }
            }
            .accessibilityIdentifier("backup.export.generatedPassword")
        }
    }

    private func buildExportButton() -> some View {
        StackBigButtonSection {
            Button {
                Task { await viewModel.export() }
            } label: {
                StackBigButtonLabel(
                    title: String(localized: "backup.export.button", defaultValue: "Export \(viewModel.uiState.itemCount) items",
                                  comment: "Backup export: main button; the argument is how many accounts and data sections are selected."),
                    isLoading: viewModel.uiState.phase == .exporting
                )
            }
            .disabled(!viewModel.uiState.canExport)
            .accessibilityIdentifier("backup.export.export")
        }
    }

    // MARK: Alerts

    private var alertTitle: String {
        switch viewModel.uiState.alert {
        case .missingCredentials:
            return String(localized: "backup.export.missing.title", defaultValue: "Some accounts can't go in the backup",
                          comment: "Backup export: alert title when selected accounts have no saved credentials.")
        case .writeFailed:
            return String(localized: "backup.export.failed.title", defaultValue: "Could not create the backup", comment: "Backup export: alert title when the file could not be created.")
        case nil:
            return ""
        }
    }

    private func alertMessage(_ alert: BackupExportAlert) -> String {
        switch alert {
        case .missingCredentials(let accounts):
            let names = accounts.map(\.name).joined(separator: ", ")
            return String(localized: "backup.export.missing.message", defaultValue: "No saved credentials were found for \(names). Export without them, or connect them again first.",
                          comment: "Backup export: alert message; the argument lists the account names without credentials.")
        case .writeFailed:
            return String(localized: "backup.export.failed.message", defaultValue: "Nothing was saved. Check the free space on this iPhone and try again.", comment: "Backup export: alert message when the file could not be created.")
        }
    }

    @ViewBuilder
    private func buildAlertActions(_ alert: BackupExportAlert) -> some View {
        switch alert {
        case .missingCredentials:
            Button(String(localized: "backup.export.missing.exportWithout", defaultValue: "Export Without Them", comment: "Backup export: missing credentials alert button that leaves those accounts out.")) {
                Task { await viewModel.exportWithoutMissingAccounts() }
            }
            Button(String(localized: "backup.export.missing.reconnect", defaultValue: "Reconnect Account", comment: "Backup export: missing credentials alert button that opens the account to connect it again.")) {
                if let account = viewModel.reconnectMissingAccount() {
                    coordinator.openAccountToReconnect(account)
                }
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                viewModel.cancelMissingCredentials()
            }
        case .writeFailed:
            Button(String(localized: "Try Again")) {
                Task { await viewModel.retryExport() }
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                viewModel.dismissAlert()
            }
        }
    }

    // MARK: Helpers

    static func color(of item: BackupExportDataItem) -> Color {
        switch item {
        case .projects:      return .blue
        case .home:          return .teal
        case .favorites:     return .yellow
        case .push:          return .red
        case .authenticator: return .indigo
        case .preferences:   return .gray
        }
    }
}
