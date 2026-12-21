import SwiftUI

// MARK: - Factory

@MainActor
struct BackupImportResultViewFactory {
    static func build(session: BackupImportSession, selection: BackupImportSelection) -> some View {
        BackupImportResultEntry(session: session, selection: selection)
    }
}

// MARK: - Entry

private struct BackupImportResultEntry: View {
    @StateObject private var viewModel: BackupImportResultViewModel

    init(session: BackupImportSession, selection: BackupImportSelection) {
        _viewModel = StateObject(wrappedValue: BackupImportResultViewModel(preview: session.preview, selection: selection))
    }

    var body: some View {
        BackupImportResultView(viewModel: viewModel)
    }
}

// MARK: - View

/// Backup import · result (plan `full-backup.md` §6.3, §6.6): "X of Y
/// items imported", what needs attention, what came over, and what to
/// finish on this iPhone. Or, when storage refused everything, "Import
/// stopped. Nothing was changed on this iPhone."
struct BackupImportResultView<ViewModel: BackupImportResultViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: BackupImportCoordinator

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "backup.import.result.title", defaultValue: "Import", comment: "Backup import: title of the result screen."))
            .navigationBarTitleDisplayMode(.inline)
            // The restore ran: going back would offer it again.
            .navigationBarBackButtonHidden(true)
            .trackScreen(.backupImportResult)
            .task { await viewModel.start() }
            .onChange(of: coordinator.wizard == nil) { _, isClosed in
                if isClosed { Task { await viewModel.wizardClosed() } }
            }
    }

    /// A stable root: no phase may ever produce an empty body, or SwiftUI
    /// would not run the lifecycle modifiers above (`.task` → `start()`),
    /// leaving a blank screen that never imports.
    private func buildContent() -> some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
            buildPhase()
        }
    }

    @ViewBuilder
    private func buildPhase() -> some View {
        switch viewModel.uiState.phase {
        case .importing:
            if let progress = viewModel.uiState.progress {
                BackupProgressView(state: progress, identifier: "backup.import.progress")
                    .trackScreen(.backupImportProgress)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("backup.import.progress")
            }
        case .stopped:
            buildStopped()
        case .done:
            buildDone()
        }
    }

    // MARK: Stopped

    private func buildStopped() -> some View {
        List {
            Section {
                StackAlertCard(
                    systemImage: "xmark.octagon.fill",
                    tint: .red,
                    title: String(localized: "backup.import.stopped.title", defaultValue: "Import stopped", comment: "Backup import: title when nothing could be written."),
                    message: String(localized: "backup.import.stopped.message", defaultValue: "Nothing was changed on this iPhone. Check the free space and try again.",
                                    comment: "Backup import: message when nothing could be written."),
                    identifier: "backup.import.stopped"
                )
            }
            StackBigButtonSection {
                Button {
                    Task { await viewModel.retry() }
                } label: {
                    StackBigButtonLabel(title: String(localized: "Try Again"))
                }
                .accessibilityIdentifier("backup.import.stopped.tryAgain")
            }
            Section {
                Button(String(localized: "backup.import.backToSelection", defaultValue: "Back to Selection", comment: "Backup import: goes back to the preview after a failed import.")) {
                    viewModel.backToSelection()
                    coordinator.backToSelection()
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("backup.import.stopped.back")
            }
        }
    }

    // MARK: Done

    private func buildDone() -> some View {
        List {
            Section {
                VStack(spacing: 12) {
                    StackIconTile(systemName: "checkmark", color: .green, size: 56, font: .title2.weight(.bold))
                    Text(String(localized: "backup.import.result.summary", defaultValue: "\(viewModel.uiState.importedCount) of \(viewModel.uiState.totalCount) items imported",
                                comment: "Backup import result: headline; the arguments are how many items were imported and how many were selected."))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("backup.import.result.done")
            }
            if !viewModel.uiState.attention.isEmpty || viewModel.uiState.isCheckingAccounts {
                buildAttention()
            }
            if !viewModel.uiState.imported.isEmpty {
                buildLines(viewModel.uiState.imported,
                           header: String(localized: "backup.import.result.imported", defaultValue: "Imported", comment: "Backup import result: header of the imported items."),
                           identifier: "backup.import.result.importedItem")
            }
            if !viewModel.uiState.notImported.isEmpty {
                buildLines(viewModel.uiState.notImported,
                           header: String(localized: "backup.import.result.notImported", defaultValue: "Not imported", comment: "Backup import result: header of the items not imported."),
                           identifier: "backup.import.result.notImportedItem")
            }
            if !viewModel.uiState.notes.isEmpty {
                Section {
                    ForEach(viewModel.uiState.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            buildFinish()
        }
        // Pinned under the list so "Done" stays in reach however long the result is.
        .safeAreaInset(edge: .bottom) {
            buildDoneBar()
        }
    }

    private func buildDoneBar() -> some View {
        StackActionBar {
            Button {
                viewModel.done()
                coordinator.close()
            } label: {
                StackBigButtonLabel(title: String(localized: "Done"))
            }
            .buttonStyle(StackBigButtonStyle())
            .accessibilityIdentifier("backup.import.result.doneButton")
        }
    }

    private func buildAttention() -> some View {
        Section {
            ForEach(viewModel.uiState.attention) { row in
                HStack(spacing: 12) {
                    StackIconTile(systemName: row.account.providerType.iconName, color: row.account.providerType.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.account.name)
                        Text(Self.reasonText(row))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if row.canFix {
                        Button(row.reason == .signIn
                               ? String(localized: "backup.import.result.signIn", defaultValue: "Sign In", comment: "Backup import result: signs in to an account that came without its sign-in.")
                               : String(localized: "backup.import.result.reconnect", defaultValue: "Reconnect", comment: "Backup import result: connects an account whose first sync failed.")) {
                            if let entry = viewModel.fix(row) {
                                coordinator.presentWizard(entry)
                            }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("backup.import.result.fix")
                    }
                }
                .accessibilityIdentifier("backup.import.result.attention")
            }
            if viewModel.uiState.isCheckingAccounts {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "backup.import.result.checking", defaultValue: "Checking the accounts…", comment: "Backup import result: the first sync of the imported accounts is running."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(String(localized: "backup.import.result.attention", defaultValue: "Needs attention", comment: "Backup import result: header of the accounts that need the user."))
        }
    }

    private func buildLines(_ lines: [BackupImportResultLine], header: String, identifier: String) -> some View {
        Section {
            ForEach(lines) { line in
                HStack(spacing: 12) {
                    Image(systemName: line.systemImage)
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title)
                        if let detail = line.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier(identifier)
            }
        } header: {
            Text(header)
        }
    }

    private func buildFinish() -> some View {
        Section {
            if let push = viewModel.uiState.push {
                buildPushRow(push)
            }
            Button {
                Task { await viewModel.restorePurchases() }
            } label: {
                HStack {
                    Label(String(localized: "backup.import.result.restorePurchases", defaultValue: "Restore Purchases", comment: "Backup import result: restores the StackConnect subscription on this iPhone."),
                          systemImage: "arrow.clockwise.circle")
                    Spacer()
                    switch viewModel.uiState.restorePurchases {
                    case .working:  ProgressView()
                    case .restored: Image(systemName: "checkmark").foregroundStyle(.green)
                    case .idle, .message: EmptyView()
                    }
                }
            }
            .disabled(viewModel.uiState.restorePurchases == .working)
            .accessibilityIdentifier("backup.import.result.restorePurchases")
            if case .message(let message) = viewModel.uiState.restorePurchases {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if viewModel.uiState.showsAllowNotifications {
                Button {
                    Task { await viewModel.allowNotifications() }
                } label: {
                    Label(String(localized: "backup.import.result.allowNotifications", defaultValue: "Allow Notifications", comment: "Backup import result: asks for the notification permission on this iPhone."),
                          systemImage: "bell.badge")
                }
                .disabled(viewModel.uiState.notifications == .denied)
                .accessibilityIdentifier("backup.import.result.allowNotifications")
                if viewModel.uiState.notifications == .denied {
                    Text(String(localized: "backup.import.result.notificationsDenied", defaultValue: "Notifications are off for StackConnect. Turn them on in the iPhone Settings app.",
                                comment: "Backup import result: notifications were refused before."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(String(localized: "backup.import.result.finish", defaultValue: "To finish on this iPhone", comment: "Backup import result: header of the steps the backup can't carry."))
        } footer: {
            Text(String(localized: "backup.import.result.finish.footer", defaultValue: "Purchases and notifications belong to each iPhone: they never travel in a backup.",
                        comment: "Backup import result: footer of the steps the backup can't carry."))
        }
    }

    private func buildPushRow(_ state: BackupPushRestoreState) -> some View {
        Label {
            Text(Self.pushText(state))
                .font(.subheadline)
        } icon: {
            Image(systemName: state == .on ? "bell.badge.fill" : "bell.slash")
                .foregroundStyle(state == .on ? Color.green : Color.orange)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state.rawValue)
        .accessibilityIdentifier("backup.import.result.push")
    }

    // MARK: Helpers

    static func pushText(_ state: BackupPushRestoreState) -> String {
        switch state {
        case .on:
            return String(localized: "backup.import.result.push.on", defaultValue: "Push alerts are on again on this iPhone",
                          comment: "Backup import result: the followed repositories and store alerts of the backup work on this iPhone.")
        case .waitingForSync:
            return String(localized: "backup.import.result.push.waitingForSync", defaultValue: "Some push alerts come back once their accounts sync",
                          comment: "Backup import result: some alerts of the backup wait for their account's first sync.")
        case .waitingForPermission:
            return String(localized: "backup.import.result.push.waitingForPermission", defaultValue: "Push alerts come back once notifications are allowed",
                          comment: "Backup import result: the alerts of the backup wait for the notification permission on this iPhone.")
        case .waitingForSubscription:
            return String(localized: "backup.import.result.push.waitingForSubscription", defaultValue: "Alerts come back when your subscription is active",
                          comment: "Backup import result: the alerts of the backup wait for an active StackConnect Push subscription; Restore Purchases is right below.")
        case .waitingForService:
            return String(localized: "backup.import.result.push.waitingForService", defaultValue: "Push alerts come back once StackConnect's push service can be reached",
                          comment: "Backup import result: the subscription could not be checked (offline); the alerts are sent later on their own.")
        }
    }

    static func reasonText(_ row: BackupImportAttentionRow) -> String {
        switch (row.reason, row.canFix) {
        case (.signIn, _):
            return String(localized: "backup.import.result.reason.signIn", defaultValue: "Came without its sign-in", comment: "Backup import result: why a personal login account needs attention.")
        case (.reconnect, true):
            return String(localized: "backup.import.result.reason.reconnect", defaultValue: "Could not sync: connect it again", comment: "Backup import result: an account whose first sync failed and can be reconnected here.")
        case (.reconnect, false):
            return String(localized: "backup.import.result.reason.later", defaultValue: "Could not sync: check it in Settings › Accounts", comment: "Backup import result: an account whose first sync failed and must be fixed from its settings.")
        }
    }
}
