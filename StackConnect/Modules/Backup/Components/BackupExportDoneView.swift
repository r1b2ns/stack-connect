import SwiftUI

/// The export's done state (prototype "Exportar · pronto"): the file
/// created, what it holds, and its way out when the share sheet closed
/// without saving it anywhere.
struct BackupExportDoneView: View {

    let done: BackupExportDone
    let shareState: BackupShareState
    let onShare: () -> Void
    let onDone: () -> Void

    var body: some View {
        List {
            buildHeader()
            buildSummary()
            buildState()
            buildActions()
        }
    }

    private func buildHeader() -> some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.green)
                    .frame(width: 56, height: 56)
                    .background(Color.green.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                Text(String(localized: "backup.export.done.title", defaultValue: "File Created", comment: "Backup export done: title once the backup file exists."))
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(String(localized: "backup.export.done.message", defaultValue: "Save it in Files, AirDrop it or send it to yourself, then open it on your new iPhone.", comment: "Backup export done: what to do with the file."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("backup.export.done")
        }
    }

    private func buildSummary() -> some View {
        Section {
            LabeledContent(String(localized: "backup.export.done.file", defaultValue: "File", comment: "Backup export done: row with the file name."), value: done.fileName)
            LabeledContent(String(localized: "backup.export.done.accounts", defaultValue: "Accounts", comment: "Backup export done: row with how many accounts went in."), value: "\(done.accountCount)")
            LabeledContent(String(localized: "backup.export.done.data", defaultValue: "Data", comment: "Backup export done: row with the data sections that went in."),
                           value: dataText)
            LabeledContent(String(localized: "backup.export.done.protection", defaultValue: "Protection", comment: "Backup export done: row saying whether the file has a password."),
                           value: done.isPasswordProtected
                               ? String(localized: "backup.export.done.password", defaultValue: "Password", comment: "Backup export done: the file is protected with a password.")
                               : String(localized: "backup.export.done.noPassword", defaultValue: "None", comment: "Backup export done: the file has no password."))
            LabeledContent(String(localized: "backup.export.done.size", defaultValue: "Size", comment: "Backup export done: row with the file size."), value: done.sizeText)
        }
    }

    private var dataText: String {
        guard !done.dataItems.isEmpty else {
            return String(localized: "backup.export.done.noData", defaultValue: "Accounts only", comment: "Backup export done: no data section went in, only accounts.")
        }
        return done.dataItems.map(\.title).formatted(.list(type: .and))
    }

    @ViewBuilder
    private func buildState() -> some View {
        switch shareState {
        case .sharing:
            EmptyView()
        case .saved:
            Section {
                StackNoticeRow(
                    text: String(localized: "backup.export.done.saved", defaultValue: "Backup saved. The copy left on this iPhone was deleted.", comment: "Backup export done: the share completed."),
                    style: .success
                )
                .accessibilityIdentifier("backup.export.saved")
            }
        case .notSaved:
            Section {
                StackAlertCard(
                    systemImage: "tray.full",
                    tint: .orange,
                    title: String(localized: "backup.export.notSaved.title", defaultValue: "The file was not saved anywhere", comment: "Backup export done: the share sheet closed without saving the file."),
                    message: String(localized: "backup.export.notSaved.message", defaultValue: "Share it again to keep it, or finish to delete it from this iPhone.", comment: "Backup export done: how to get out of the not saved state."),
                    identifier: "backup.export.notSaved"
                ) {
                    Button(String(localized: "Share"), action: onShare)
                        .accessibilityIdentifier("backup.export.shareAgain")
                    Button(String(localized: "Done"), action: onDone)
                }
            }
        }
    }

    private func buildActions() -> some View {
        StackBigButtonSection {
            Button(action: onDone) {
                StackBigButtonLabel(title: String(localized: "Done"))
            }
            .accessibilityIdentifier("backup.export.doneButton")
        }
    }
}
