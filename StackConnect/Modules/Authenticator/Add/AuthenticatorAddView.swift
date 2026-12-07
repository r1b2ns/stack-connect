import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Factory

@MainActor
struct AuthenticatorAddViewFactory {
    /// The Add sheet: its own stack, opened on `start`; `onFinish` closes it,
    /// `onImport` closes it after codes were imported (their count).
    static func build(
        start: AuthenticatorAddStart,
        onFinish: @escaping () -> Void,
        onImport: @escaping (Int) -> Void = { _ in }
    ) -> some View {
        AuthenticatorAddEntry(start: start, onFinish: onFinish, onImport: onImport)
    }
}

// MARK: - Entry

private struct AuthenticatorAddEntry: View {
    @StateObject private var coordinator: AuthenticatorAddCoordinator
    @StateObject private var viewModel = AuthenticatorAddViewModel()
    let start: AuthenticatorAddStart

    init(start: AuthenticatorAddStart, onFinish: @escaping () -> Void, onImport: @escaping (Int) -> Void) {
        self.start = start
        _coordinator = StateObject(wrappedValue: AuthenticatorAddCoordinator(onFinish: onFinish, onImport: onImport))
    }

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            buildRoot()
                .stackNavigationDestination(for: AuthenticatorAddRoute.self) { route in
                    buildDestination(route)
                }
        }
        .environmentObject(coordinator)
    }

    @ViewBuilder
    private func buildRoot() -> some View {
        switch start {
        case .options:
            AuthenticatorAddView(viewModel: viewModel)
        case .scan:
            AuthenticatorScannerViewFactory.build(showsCancel: true)
        case .manual:
            AuthenticatorEntryViewFactory.build(mode: .manual(link: nil), showsCancel: true) {
                coordinator.finish()
            }
        }
    }

    @ViewBuilder
    private func buildDestination(_ route: AuthenticatorAddRoute) -> some View {
        switch route {
        case .scanner:
            AuthenticatorScannerViewFactory.build(showsCancel: false)
        case .manualEntry(let link):
            AuthenticatorEntryViewFactory.build(mode: .manual(link: link), showsCancel: false) {
                coordinator.finish()
            }
        case .confirm(let draft):
            AuthenticatorEntryViewFactory.build(mode: .scanned(draft), showsCancel: false) {
                coordinator.finish()
            }
        case .importScanner(let seed):
            AuthenticatorScannerViewFactory.build(mode: .googleImport, seed: seed, showsCancel: false)
        case .importPreview(let result, let source):
            // Always pushed (never the root): the system Back is the way out.
            AuthenticatorImportPreviewViewFactory.build(result: result, source: source, presentation: .pushed)
        }
    }
}

// MARK: - View

/// The Add sheet's option list: Scan QR code, Enter setup key, Choose photo,
/// the imports (Google Authenticator, Bitwarden), and the connected accounts
/// that have no code yet.
struct AuthenticatorAddView<ViewModel: AuthenticatorAddViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: AuthenticatorAddCoordinator
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var isPickingImportFile = false

    var body: some View {
        List {
            buildOptionsSection()
            buildImportSection()
            if !viewModel.uiState.suggestions.isEmpty {
                buildSuggestionsSection()
            }
        }
        .navigationTitle(String(localized: "Add Code", comment: "Authenticator list: toolbar button that adds a code."))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel")) { coordinator.finish() }
            }
        }
        .task { await viewModel.load() }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task { await handlePhoto(item) }
        }
        .fileImporter(
            isPresented: $isPickingImportFile,
            allowedContentTypes: [.json, .commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await handleImportFile(url) }
            case .failure(let error):
                viewModel.handleFilePickerFailure(error)
            }
        }
        .trackScreen(.authenticatorAdd)
    }

    private func buildOptionsSection() -> some View {
        Section {
            Button {
                coordinator.showScanner()
            } label: {
                AuthenticatorOptionLabel(
                    title: String(localized: "Scan QR Code", comment: "Authenticator: add a code by scanning its QR code."),
                    subtitle: String(localized: "Use the camera on the code the service shows", comment: "Authenticator Add: subtitle of Scan QR code."),
                    systemImage: "qrcode.viewfinder",
                    color: .blue
                )
            }
            Button {
                coordinator.showManualEntry()
            } label: {
                AuthenticatorOptionLabel(
                    title: String(localized: "Enter Setup Key", comment: "Authenticator: add a code by typing its setup key."),
                    subtitle: String(localized: "Type the key shown next to the QR code", comment: "Authenticator Add: subtitle of Enter setup key."),
                    systemImage: "keyboard",
                    color: .gray
                )
            }
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                AuthenticatorOptionLabel(
                    title: String(localized: "Choose Photo", comment: "Authenticator: read a setup QR code from a picture."),
                    subtitle: String(localized: "Read the QR code from a screenshot or picture", comment: "Authenticator Add: subtitle of Choose photo."),
                    systemImage: "photo.on.rectangle",
                    color: .green
                )
            }
        } footer: {
            if viewModel.uiState.isReadingPhoto || viewModel.uiState.isReadingFile {
                ProgressView()
            } else if let message = viewModel.uiState.message {
                Text(message)
                    .foregroundStyle(.red)
            }
        }
        .foregroundStyle(.primary)
    }

    private func buildImportSection() -> some View {
        Section {
            Button {
                coordinator.showImportScanner()
            } label: {
                AuthenticatorOptionLabel(
                    title: String(localized: "Import from Google Authenticator", comment: "Authenticator: import the codes of a Google Authenticator export."),
                    subtitle: String(localized: "Scan the QR codes of Transfer Accounts › Export Accounts", comment: "Authenticator Add: subtitle of Import from Google Authenticator."),
                    systemImage: "square.and.arrow.down.on.square",
                    color: .orange
                )
            }
            .accessibilityIdentifier("authenticator.add.importGoogle")
            Button {
                #if DEBUG
                if let fixture = FakeBitwardenExport.fileURLIfRequested() {
                    Task { await handleImportFile(fixture) }
                    return
                }
                #endif
                isPickingImportFile = true
            } label: {
                AuthenticatorOptionLabel(
                    title: String(localized: "Import from Bitwarden", comment: "Authenticator: import the codes of a Bitwarden export file."),
                    subtitle: String(localized: "Choose an unencrypted .json or .csv export", comment: "Authenticator Add: subtitle of Import from Bitwarden."),
                    systemImage: "doc.badge.arrow.up",
                    color: .indigo
                )
            }
            .accessibilityIdentifier("authenticator.add.importBitwarden")
        } header: {
            Text(String(localized: "Import"))
        }
        .foregroundStyle(.primary)
    }

    private func buildSuggestionsSection() -> some View {
        Section {
            ForEach(viewModel.uiState.suggestions) { suggestion in
                Button {
                    coordinator.showManualEntry(link: suggestion)
                } label: {
                    HStack(spacing: 12) {
                        StackIconTile(systemName: suggestion.provider.iconName, color: suggestion.provider.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.issuer)
                                .foregroundStyle(.primary)
                            Text(suggestion.accountName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "plus.circle")
                            .foregroundStyle(.tint)
                    }
                }
            }
        } header: {
            Text(String(localized: "Suggested for your accounts", comment: "Authenticator Add: section of connected accounts without a code."))
        } footer: {
            Text(String(localized: "Accounts you connected with an Apple ID or Google sign-in that have no code here yet.", comment: "Authenticator Add: footer of the suggestions."))
        }
    }

    private func handlePhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        switch await viewModel.handlePickedImage(data) {
        case .draft(let draft):
            coordinator.showConfirm(draft)
        case .importPreview(let result):
            coordinator.showImportPreview(result, source: .googleAuthenticator)
        case .importScanner(let seed):
            coordinator.showImportScanner(seed: seed)
        case .none:
            break
        }
    }

    private func handleImportFile(_ url: URL) async {
        if let result = await viewModel.handleBitwardenFile(url) {
            coordinator.showImportPreview(result, source: .bitwarden)
        }
    }
}

/// A row of the Add options: icon tile, title, subtitle and a chevron.
private struct AuthenticatorOptionLabel: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: systemImage, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
