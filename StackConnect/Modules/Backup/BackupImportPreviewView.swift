import SwiftUI

// MARK: - Factory

@MainActor
struct BackupImportPreviewViewFactory {
    static func build(session: BackupImportSession) -> some View {
        BackupImportPreviewEntry(session: session)
    }
}

// MARK: - Entry

private struct BackupImportPreviewEntry: View {
    let session: BackupImportSession
    @StateObject private var viewModel: BackupImportPreviewViewModel

    init(session: BackupImportSession) {
        self.session = session
        _viewModel = StateObject(wrappedValue: BackupImportPreviewViewModel(preview: session.preview))
    }

    var body: some View {
        BackupImportPreviewView(viewModel: viewModel, session: session)
    }
}

// MARK: - View

/// Backup import · preview and selection (plan `full-backup.md` §6.1): the
/// file's header, its accounts with "Already here" (Replace / Keep both /
/// Skip) and "Sign in again", its data sections, and "Import N items".
struct BackupImportPreviewView<ViewModel: BackupImportPreviewViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let session: BackupImportSession
    @EnvironmentObject private var coordinator: BackupImportCoordinator

    var body: some View {
        List {
            buildHeader()
            if !viewModel.uiState.accounts.isEmpty || viewModel.uiState.hiddenAccountCount > 0 {
                buildAccountsSection()
            }
            if !viewModel.uiState.dataRows.isEmpty {
                buildDataSection()
            }
            buildImportButton()
        }
        .navigationTitle(String(localized: "backup.import.preview.title", defaultValue: "Backup Contents", comment: "Backup import: title of the preview screen."))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.backupImportPreview)
    }

    // MARK: Header

    private func buildHeader() -> some View {
        Section {
            LabeledContent(String(localized: "backup.import.preview.created", defaultValue: "Created", comment: "Backup import preview: label of the date the backup was made.")) {
                Text(viewModel.uiState.createdAt.formatted(date: .abbreviated, time: .shortened))
            }
            LabeledContent(String(localized: "backup.import.preview.appVersion", defaultValue: "App version", comment: "Backup import preview: label of the app version that made the backup.")) {
                Text(viewModel.uiState.appVersion)
            }
            LabeledContent(String(localized: "backup.import.preview.protection", defaultValue: "Protection", comment: "Backup import preview: label of whether the backup has a password.")) {
                Text(viewModel.uiState.isPasswordProtected
                     ? String(localized: "backup.import.preview.protected", defaultValue: "Password", comment: "Backup import preview: the backup has a password.")
                     : String(localized: "backup.import.preview.unprotected", defaultValue: "No password", comment: "Backup import preview: the backup has no password."))
            }
            LabeledContent(String(localized: "backup.import.preview.accounts", defaultValue: "Accounts", comment: "Backup import preview: label of how many accounts the backup has.")) {
                Text("\(viewModel.uiState.accounts.count)")
            }
        }
        .accessibilityIdentifier("backup.import.preview.header")
    }

    // MARK: Accounts

    private func buildAccountsSection() -> some View {
        Section {
            ForEach(viewModel.uiState.accounts) { row in
                buildAccountRow(row)
            }
        } header: {
            HStack {
                Text(String(localized: "backup.export.accounts.header", defaultValue: "Accounts · \(viewModel.uiState.selectedAccountCount) of \(viewModel.uiState.accounts.count)",
                            comment: "Backup export: header of the accounts list; the arguments are how many are selected and how many there are."))
                Spacer()
                if !viewModel.uiState.selectableAccounts.isEmpty {
                    buildSelectAllButton()
                }
            }
        } footer: {
            buildAccountsFooter()
        }
    }

    @ViewBuilder
    private func buildAccountRow(_ row: BackupImportAccountRow) -> some View {
        Button {
            viewModel.toggleAccount(id: row.id)
        } label: {
            StackSelectableRow(
                title: row.name,
                subtitle: row.subtitle,
                isSelected: row.isSelected,
                note: row.isSelectable ? nil : String(localized: "backup.import.preview.unusable", defaultValue: "Can't be imported",
                                                      comment: "Backup import preview: an account whose keys in the file are not valid.")
            ) {
                StackIconTile(systemName: row.provider.iconName, color: row.provider.color)
            }
        }
        .disabled(!row.isSelectable)
        .accessibilityIdentifier("backup.import.preview.account")
        if row.preview.isAlreadyHere || row.preview.needsSignIn {
            buildBadges(row)
        }
        if row.preview.isAlreadyHere, row.isSelected {
            Picker(String(localized: "backup.import.preview.conflict", defaultValue: "Already here", comment: "Backup import preview: badge and picker label of an account already on this iPhone."),
                   selection: Binding(
                    get: { row.choice },
                    set: { viewModel.setChoice($0, forAccount: row.id) }
                   )) {
                ForEach(BackupConflictChoice.allCases) { choice in
                    Text(Self.title(of: choice)).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("backup.import.preview.conflictChoice")
        }
    }

    private func buildBadges(_ row: BackupImportAccountRow) -> some View {
        HStack(spacing: 6) {
            if row.preview.isAlreadyHere {
                StackCapsuleBadge(title: String(localized: "backup.import.preview.conflict", defaultValue: "Already here", comment: "Backup import preview: badge and picker label of an account already on this iPhone."),
                                  color: .orange)
                    .accessibilityIdentifier("backup.import.preview.alreadyHere")
            }
            if row.preview.needsSignIn {
                StackCapsuleBadge(title: String(localized: "backup.import.preview.signIn", defaultValue: "Sign in again", comment: "Backup import preview: badge of an account that comes without its sign-in."),
                                  color: .blue)
                    .accessibilityIdentifier("backup.import.preview.signInAgain")
            }
            Spacer()
        }
        .listRowSeparator(.hidden, edges: .top)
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
        .accessibilityIdentifier("backup.import.preview.selectAll")
    }

    private func buildAccountsFooter() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "backup.import.preview.accounts.footer", defaultValue: "Already here: Replace keeps this iPhone's data for the account, Keep Both adds a copy, Skip leaves it as it is. Sign in again: the account comes without its sign-in.",
                        comment: "Backup import preview: footer of the accounts list explaining the badges and choices."))
            if viewModel.uiState.hiddenAccountCount > 0 {
                Text(String(localized: "backup.import.preview.hidden", defaultValue: "Accounts not available in this version: \(viewModel.uiState.hiddenAccountCount)",
                            comment: "Backup import preview: accounts of a service this version doesn't offer, left out; the argument is how many."))
                    .accessibilityIdentifier("backup.import.preview.hidden")
            }
        }
    }

    // MARK: Data

    private func buildDataSection() -> some View {
        Section {
            ForEach(viewModel.uiState.dataRows) { row in
                Button {
                    viewModel.toggleDataItem(row.item)
                } label: {
                    StackSelectableRow(title: row.item.title, subtitle: row.summary, isSelected: row.isSelected) {
                        StackIconTile(systemName: row.item.systemImage, color: BackupExportView<BackupExportViewModel>.color(of: row.item))
                    }
                }
                .accessibilityIdentifier("backup.import.preview.data.\(row.item.rawValue)")
            }
            if let profile = viewModel.uiState.profile {
                BackupProfileRow(
                    profile: profile,
                    subtitle: String(localized: "backup.import.preview.profile.summary", defaultValue: "Always imported",
                                     comment: "Backup import preview: caption of the read-only profile line; the profile is imported whatever is selected.")
                )
                .accessibilityIdentifier("backup.import.preview.profile")
            }
        } header: {
            Text(String(localized: "backup.export.data.header", defaultValue: "Data and Settings", comment: "Backup export: header of the data sections list."))
        } footer: {
            Text(String(localized: "backup.import.preview.data.footer", defaultValue: "Nothing on this iPhone is deleted. The Home is replaced by the one in the backup.",
                        comment: "Backup import preview: footer of the data list."))
        }
    }

    private func buildImportButton() -> some View {
        StackBigButtonSection {
            Button {
                if let selection = viewModel.confirm() {
                    coordinator.confirmImport(session, selection: selection)
                }
            } label: {
                StackBigButtonLabel(
                    title: String(localized: "backup.import.button", defaultValue: "Import \(viewModel.uiState.itemCount) items",
                                  comment: "Backup import preview: main button; the argument is how many accounts and data sections are selected.")
                )
            }
            .disabled(!viewModel.uiState.canImport)
            .accessibilityIdentifier("backup.import.preview.import")
        }
    }

    // MARK: Helpers

    static func title(of choice: BackupConflictChoice) -> String {
        switch choice {
        case .replace:
            return String(localized: "backup.import.choice.replace", defaultValue: "Replace", comment: "Backup import preview: updates the account already on this iPhone from the backup.")
        case .keepBoth:
            return String(localized: "backup.import.choice.keepBoth", defaultValue: "Keep Both", comment: "Backup import preview: adds the backup's account as a second copy.")
        case .skip:
            return String(localized: "backup.import.choice.skip", defaultValue: "Skip", comment: "Backup import preview: leaves the account already on this iPhone as it is.")
        }
    }
}
