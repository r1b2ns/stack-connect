import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Factory

@MainActor
struct BackupImportViewFactory {
    /// The whole import flow (choose file → password → preview → result),
    /// with its own navigation stack: present it as a sheet.
    static func build(request: BackupImportRequest, onClose: @escaping () -> Void) -> some View {
        BackupImportEntry(request: request, onClose: onClose)
    }
}

// MARK: - Host

extension View {
    /// Hosts the backup import flow (`BackupImportPresenter`) over the app:
    /// Settings and incoming `.scbackup` files ask the presenter, this
    /// presents it. Also says "Backups are not available yet" for a file
    /// received while the flag is OFF. While the onboarding is on screen (or
    /// about to be) it hosts both instead (`backupImportOnboardingHost`).
    func backupImportHost(_ presenter: BackupImportPresenter = .shared, lock: AppLocking = AppLockController.shared) -> some View {
        modifier(BackupImportHostModifier(presenter: presenter, lock: lock))
    }

    /// The onboarding's host of the import flow (plan `full-backup.md` §7):
    /// "restore from a backup" and files received during the onboarding.
    /// `onClose` runs once the flow closed, with what it imported.
    func backupImportOnboardingHost(
        _ presenter: BackupImportPresenter = .shared,
        onClose: @escaping (BackupImportReport?) -> Void
    ) -> some View {
        modifier(BackupImportOnboardingHostModifier(presenter: presenter, onClose: onClose))
    }
}

private struct BackupImportHostModifier: ViewModifier {
    @ObservedObject var presenter: BackupImportPresenter
    let lock: AppLocking

    func body(content: Content) -> some View {
        content
            #if DEBUG
            // Fake data mode: `-StackFakeBackupIncoming` opens a backup of
            // the fake data as if it came from Files.
            .task { await FakeBackupIncomingFile.deliverIfAsked(to: presenter) }
            #endif
            // Push settings of an earlier restore still waiting for the relay.
            .task { await BackupPushReconnector.shared.reconnect() }
            // A received file opens once the app is unlocked.
            .onReceive(presenter.$pendingIncoming.combineLatest(lock.lockStatePublisher)) { url, isLocked in
                if url != nil, !isLocked { presenter.openPendingIncoming() }
            }
            .sheet(item: Binding(
                get: { presenter.hostsInOnboarding ? nil : presenter.request },
                set: { if $0 == nil, !presenter.hostsInOnboarding { presenter.dismiss() } }
            )) { request in
                BackupImportViewFactory.build(request: request) {
                    presenter.dismiss()
                }
                .interactiveDismissDisabled()
            }
            .backupUnavailableAlert(isPresented: Binding(
                get: { presenter.showsUnavailable && !presenter.hostsInOnboarding },
                set: { presenter.showsUnavailable = $0 }
            ))
    }
}

private struct BackupImportOnboardingHostModifier: ViewModifier {
    @ObservedObject var presenter: BackupImportPresenter
    let onClose: (BackupImportReport?) -> Void

    func body(content: Content) -> some View {
        content
            // Once the onboarding's own cover has finished presenting: a
            // file received at launch opens over it, not mid-transition.
            // Not undone on disappear (the account wizard covers the
            // onboarding, from it or from the import flow): the onboarding's
            // end says when (`BackupImportPresenter.onboardingDidEnd`).
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                presenter.onboardingDidAppear()
            }
            // A `.scbackup` opened while the onboarding covers the app
            // (the root's handler may not get it under the cover).
            .onOpenURL { url in
                if BackupFileType.isBackup(url) { presenter.receive(url) }
            }
            .sheet(item: Binding(
                get: { presenter.isOnboardingOnScreen ? presenter.request : nil },
                set: { if $0 == nil { presenter.dismiss() } }
            ), onDismiss: {
                onClose(presenter.takeLastImport())
            }, content: { request in
                BackupImportViewFactory.build(request: request) {
                    presenter.dismiss()
                }
                .interactiveDismissDisabled()
            })
            .backupUnavailableAlert(isPresented: Binding(
                get: { presenter.showsUnavailable && presenter.isOnboardingOnScreen },
                set: { presenter.showsUnavailable = $0 }
            ))
    }
}

private extension View {
    /// "Backups are not available yet": a backup received with the flag OFF.
    func backupUnavailableAlert(isPresented: Binding<Bool>) -> some View {
        alert(
            String(localized: "backup.import.unavailable.title", defaultValue: "Backups are not available yet",
                   comment: "Alert when a backup file is opened while the backup feature is off."),
            isPresented: isPresented
        ) {
            Button(String(localized: "OK")) {}
        } message: {
            Text(String(localized: "backup.import.unavailable.message", defaultValue: "This version of StackConnect can't import backups yet. Keep the file: you can import it after an update.",
                        comment: "Alert message when a backup file is opened while the backup feature is off."))
        }
    }
}

// MARK: - Entry

/// Owns the flow's coordinator and the first screen's ViewModel.
private struct BackupImportEntry: View {
    let request: BackupImportRequest
    @StateObject private var coordinator: BackupImportCoordinator
    @StateObject private var viewModel: BackupImportViewModel

    init(request: BackupImportRequest, onClose: @escaping () -> Void) {
        self.request = request
        _coordinator = StateObject(wrappedValue: BackupImportCoordinator(onClose: onClose))
        _viewModel = StateObject(wrappedValue: BackupImportViewModel(source: request.source))
    }

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            BackupImportView(viewModel: viewModel, source: request.source, incomingFileURL: request.fileURL)
                .backupImportDestinations()
        }
        .environmentObject(coordinator)
        .fullScreenCover(item: $coordinator.wizard) { wizard in
            AccountWizardViewFactory.build(entry: wizard.entry, source: .settings, importFileURL: wizard.importFileURL) {
                coordinator.dismissWizard()
            }
        }
    }
}

// MARK: - Destinations

private extension View {
    func backupImportDestinations() -> some View {
        navigationDestination(for: BackupImportRoute.self) { route in
            switch route {
            case .preview(let session):
                BackupImportPreviewViewFactory.build(session: session)
            case .result(let session, let selection):
                BackupImportResultViewFactory.build(session: session, selection: selection)
            }
        }
    }
}

// MARK: - View

/// Backup import · choose file and password (plan `full-backup.md` §5.2,
/// §6.6): what to do on the old iPhone, the file picker, the password of a
/// protected file and the file errors.
struct BackupImportView<ViewModel: BackupImportViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let source: BackupImportSource
    /// A file received from outside the app, opened on appear.
    var incomingFileURL: URL?
    @EnvironmentObject private var coordinator: BackupImportCoordinator
    @Environment(\.openURL) private var openURL

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "backup.import.title", defaultValue: "Import Backup", comment: "Backup import: screen title, and the Settings › Backup row that opens it."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .trackScreen(.backupImport)
            .task {
                if let incomingFileURL, let preview = await viewModel.openIncomingFile(incomingFileURL) {
                    showPreview(preview)
                }
            }
            .fileImporter(isPresented: $viewModel.uiState.showsFilePicker, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else {
                        viewModel.filePickerCancelled()
                        return
                    }
                    Task {
                        if let preview = await viewModel.filePicked(url) { showPreview(preview) }
                    }
                case .failure:
                    viewModel.filePickerFailed()
                }
            } onCancellation: {
                viewModel.filePickerCancelled()
            }
            .sheet(isPresented: Binding(
                get: { viewModel.uiState.showsForgotPassword },
                set: { if !$0 { viewModel.dismissForgotPassword() } }
            )) {
                buildForgotPasswordSheet()
            }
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
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch viewModel.uiState.phase {
        case .pick:
            buildPick()
        case .opening:
            VStack(spacing: 12) {
                ProgressView()
                Text(String(localized: "backup.import.opening", defaultValue: "Opening the backup…", comment: "Backup import: shown while the file is decrypted and read."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("backup.import.opening")
        case .password:
            buildPassword()
        }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        switch viewModel.uiState.phase {
        case .pick, .opening:
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel")) { coordinator.close() }
                    .accessibilityIdentifier("backup.import.close")
            }
        case .password:
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel")) { viewModel.cancelPassword() }
                    .accessibilityIdentifier("backup.import.cancelPassword")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "backup.import.open", defaultValue: "Open", comment: "Backup import: opens the file with the password typed.")) {
                    openWithPassword()
                }
                .disabled(!viewModel.uiState.canOpen)
                .accessibilityIdentifier("backup.import.openButton")
            }
        }
    }

    // MARK: Pick

    private func buildPick() -> some View {
        List {
            Section {
                VStack(spacing: 12) {
                    StackIconTile(systemName: "iphone.and.arrow.forward", color: .blue, size: 56, font: .title2)
                    Text(String(localized: "backup.import.pick.title", defaultValue: "Bring everything from another iPhone",
                                comment: "Backup import: title of the choose file screen."))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                StackNumberedStepRow(number: 1, title: String(localized: "backup.import.pick.step1", defaultValue: "On the old iPhone, open Settings › Backup › Export Backup.",
                                                              comment: "Backup import: first step to move to a new iPhone."))
                StackNumberedStepRow(number: 2, title: String(localized: "backup.import.pick.step2", defaultValue: "Send the file to this iPhone with AirDrop, Files or Mail.",
                                                              comment: "Backup import: second step to move to a new iPhone."))
                StackNumberedStepRow(number: 3, title: String(localized: "backup.import.pick.step3", defaultValue: "Choose the file here and type its password, if it has one.",
                                                              comment: "Backup import: third step to move to a new iPhone."))
            } footer: {
                Text(String(localized: "backup.import.pick.footer", defaultValue: "Importing deletes nothing. Accounts already on this iPhone are marked in the preview, and you choose what to do with each one.",
                            comment: "Backup import: footer of the choose file screen."))
            }
            StackBigButtonSection {
                Button {
                    viewModel.chooseFile()
                } label: {
                    StackBigButtonLabel(title: String(localized: "backup.import.chooseFile", defaultValue: "Choose File", comment: "Backup import: opens the file picker."))
                }
                .accessibilityIdentifier("backup.import.chooseFile")
            }
        }
    }

    // MARK: Password

    private func buildPassword() -> some View {
        List {
            Section {
                VStack(spacing: 12) {
                    StackIconTile(systemName: "lock.fill", color: .blue, size: 56, font: .title2)
                    Text(String(localized: "backup.import.password.title", defaultValue: "This backup has a password",
                                comment: "Backup import: title of the password screen."))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    if let fileName = viewModel.uiState.fileName {
                        Text(fileName)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                StackRevealableSecureField(
                    title: String(localized: "Password"),
                    text: $viewModel.uiState.password,
                    trackingScreen: .backupImport,
                    revealButton: .togglePasswordVisibility,
                    showLabel: String(localized: "Show password"),
                    hideLabel: String(localized: "Hide password"),
                    identifier: "backup.import.password"
                )
                .onSubmit { openWithPassword() }
                if viewModel.uiState.showsWrongPassword {
                    buildWrongPassword()
                }
            } footer: {
                Text(String(localized: "backup.import.password.footer", defaultValue: "The password set when the backup was exported on the other iPhone.",
                            comment: "Backup import: footer under the password field."))
            }
        }
    }

    private func buildWrongPassword() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "backup.import.wrongPassword", defaultValue: "Incorrect password or damaged file",
                        comment: "Backup import: inline error when the password doesn't open the file."))
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityIdentifier("backup.import.wrongPassword")
            HStack {
                Button(String(localized: "backup.import.anotherFile", defaultValue: "Another File", comment: "Backup import: picks another backup file.")) {
                    viewModel.anotherFile()
                }
                .accessibilityIdentifier("backup.import.anotherFile")
                Spacer()
                Button(String(localized: "backup.import.forgotPassword", defaultValue: "Forgot Password", comment: "Backup import: explains what to do without the password.")) {
                    viewModel.forgotPassword()
                }
                .accessibilityIdentifier("backup.import.forgotPassword")
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
        }
    }

    private func buildForgotPasswordSheet() -> some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        StackIconTile(systemName: "key.slash.fill", color: .orange, size: 56, font: .title2)
                        Text(String(localized: "backup.import.forgot.title", defaultValue: "The password can't be recovered",
                                    comment: "Backup import: title of the forgot password sheet."))
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(String(localized: "backup.import.forgot.message", defaultValue: "The backup is encrypted with its password and StackConnect never keeps a copy. Export a new backup on the old iPhone, or connect your accounts here one by one.",
                                    comment: "Backup import: message of the forgot password sheet."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    Button(String(localized: "backup.import.anotherFile", defaultValue: "Another File", comment: "Backup import: picks another backup file.")) {
                        viewModel.anotherFile()
                    }
                    .accessibilityIdentifier("backup.import.forgot.anotherFile")
                    Button(String(localized: "backup.import.connectManually", defaultValue: "Connect Accounts Manually", comment: "Backup import: opens the account wizard instead of the backup.")) {
                        viewModel.connectAccountsManually()
                        coordinator.connectAccountsManually()
                    }
                    .accessibilityIdentifier("backup.import.forgot.connectManually")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) { viewModel.dismissForgotPassword() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Alerts

    private var alertTitle: String {
        switch viewModel.uiState.alert {
        case .notABackup:
            return String(localized: "backup.import.notABackup.title", defaultValue: "This file is not a backup", comment: "Backup import: alert title when a per-account export file was picked.")
        case .unreadable:
            return String(localized: "backup.import.unreadable.title", defaultValue: "Could not read the file", comment: "Backup import: alert title when the file is not a StackConnect backup or is damaged.")
        case .newerSchema:
            return String(localized: "backup.import.newer.title", defaultValue: "Update StackConnect", comment: "Backup import: alert title when the backup was made by a newer version of the app.")
        case nil:
            return ""
        }
    }

    private func alertMessage(_ alert: BackupImportAlert) -> String {
        switch alert {
        case .notABackup:
            return String(localized: "backup.import.notABackup.message", defaultValue: "It holds a single account exported from another iPhone. You can import that account instead.",
                          comment: "Backup import: alert message when a per-account export file was picked.")
        case .unreadable:
            return String(localized: "backup.import.unreadable.message", defaultValue: "It isn't a StackConnect backup, or it was damaged while being copied. Nothing was changed.",
                          comment: "Backup import: alert message when the file can't be read.")
        case .newerSchema:
            return String(localized: "backup.import.newer.message", defaultValue: "This backup was made by a newer version of StackConnect. Update the app to import it.",
                          comment: "Backup import: alert message when the backup was made by a newer version of the app.")
        }
    }

    @ViewBuilder
    private func buildAlertActions(_ alert: BackupImportAlert) -> some View {
        switch alert {
        case .notABackup:
            Button(String(localized: "backup.import.importAccount", defaultValue: "Import the Account", comment: "Backup import: imports the single account of a per-account export file.")) {
                if let url = viewModel.importAccountFile() { coordinator.importAccountFile(url) }
            }
            Button(String(localized: "backup.import.chooseAnother", defaultValue: "Choose Another File", comment: "Backup import: picks another file after an error.")) {
                viewModel.anotherFile()
            }
            Button(String(localized: "Cancel"), role: .cancel) { viewModel.dismissAlert() }
        case .unreadable:
            Button(String(localized: "backup.import.chooseAnother", defaultValue: "Choose Another File", comment: "Backup import: picks another file after an error.")) {
                viewModel.anotherFile()
            }
            Button(String(localized: "Cancel"), role: .cancel) { viewModel.dismissAlert() }
        case .newerSchema:
            Button(String(localized: "backup.import.openAppStore", defaultValue: "Open the App Store", comment: "Backup import: opens StackConnect on the App Store to update it.")) {
                viewModel.openAppStore()
                if let url = URL(string: PermissionRequestMessage.appStoreLink) { openURL(url) }
            }
            Button(String(localized: "Cancel"), role: .cancel) { viewModel.dismissAlert() }
        }
    }

    // MARK: Helpers

    private func openWithPassword() {
        Task {
            if let preview = await viewModel.openWithPassword() { showPreview(preview) }
        }
    }

    private func showPreview(_ preview: BackupPreview) {
        coordinator.showPreview(BackupImportSession(preview: preview, source: source))
    }
}
