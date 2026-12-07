import PhotosUI
import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorScannerViewFactory {
    /// `seed`: an export code already read (Add › Choose Photo) when
    /// importing a Google Authenticator export.
    static func build(
        mode: AuthenticatorScannerMode = .add,
        seed: GoogleAuthenticatorMigrationBatch? = nil,
        showsCancel: Bool
    ) -> some View {
        AuthenticatorScannerEntry(mode: mode, seed: seed, showsCancel: showsCancel)
    }
}

// MARK: - Entry

private struct AuthenticatorScannerEntry: View {
    @StateObject private var viewModel: AuthenticatorScannerViewModel
    let showsCancel: Bool

    init(mode: AuthenticatorScannerMode, seed: GoogleAuthenticatorMigrationBatch?, showsCancel: Bool) {
        self.showsCancel = showsCancel
        _viewModel = StateObject(wrappedValue: AuthenticatorScannerViewModel(mode: mode, seed: seed))
    }

    var body: some View {
        AuthenticatorScannerView(viewModel: viewModel, showsCancel: showsCancel)
    }
}

// MARK: - View

struct AuthenticatorScannerView<ViewModel: AuthenticatorScannerViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let showsCancel: Bool
    @EnvironmentObject private var coordinator: AuthenticatorAddCoordinator
    @Environment(\.openURL) private var openURL
    @State private var pickedPhoto: PhotosPickerItem?

    var body: some View {
        buildContent()
            .navigationTitle(viewModel.uiState.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) { coordinator.finish() }
                    }
                }
            }
            .task { await viewModel.checkCameraAccess() }
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                pickedPhoto = nil
                Task { await handlePhoto(item) }
            }
            .trackScreen(viewModel.uiState.mode == .googleImport ? .authenticatorImportScanner : .authenticatorScanner)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch viewModel.uiState.cameraAccess {
        case .undetermined:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .authorized:
            buildCamera()
        case .denied:
            buildUnavailable(
                title: String(localized: "Camera Access Off", comment: "Authenticator scanner: the camera permission was denied."),
                message: String(localized: "Allow StackConnect to use the camera in Settings to scan setup QR codes, or add the code another way.", comment: "Authenticator scanner: message when camera access is denied."),
                showsSettings: true
            )
        case .unavailable:
            buildUnavailable(
                title: String(localized: "No Camera", comment: "Authenticator scanner: the device has no camera."),
                message: viewModel.uiState.isImporting
                    ? String(localized: "This device has no camera. Choose a screenshot of the export QR code.", comment: "Authenticator import scanner: message on a device without camera.")
                    : String(localized: "This device has no camera. Choose a photo of the QR code or enter the setup key.", comment: "Authenticator scanner: message on a device without camera."),
                showsSettings: false
            )
        }
    }

    // MARK: - Camera

    private func buildCamera() -> some View {
        ZStack {
            AuthenticatorQRCameraView(isTorchOn: viewModel.uiState.isTorchOn) { payload in
                handle(viewModel.handleScanned(payload))
            }
            .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 20) {
                Spacer()
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(.white, lineWidth: 4)
                    .frame(width: 250, height: 250)
                    .shadow(radius: 8)
                    .accessibilityHidden(true)
                buildMessage()
                if viewModel.uiState.isImporting {
                    buildImportProgress()
                        .foregroundStyle(.white)
                }
                Spacer()
                buildControls()
            }
            .padding()
        }
    }

    @ViewBuilder
    private func buildMessage() -> some View {
        Text(viewModel.uiState.message ?? buildInstructions())
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .foregroundStyle(viewModel.uiState.message == nil ? Color.white : Color.yellow)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
    }

    private func buildControls() -> some View {
        HStack(spacing: 12) {
            if viewModel.uiState.hasTorch {
                Button {
                    viewModel.toggleTorch()
                } label: {
                    Image(systemName: viewModel.uiState.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .accessibilityLabel(String(localized: "Flashlight", comment: "Authenticator scanner: toggles the flashlight."))
            }
            if !viewModel.uiState.isImporting {
                buildEnterKeyButton()
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
            buildPhotoPicker()
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .font(.subheadline.weight(.semibold))
    }

    // MARK: - Unavailable

    private func buildUnavailable(title: String, message: String, showsSettings: Bool) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "camera.fill")
        } description: {
            VStack(spacing: 12) {
                Text(viewModel.uiState.message ?? message)
                if viewModel.uiState.isImporting {
                    Text(buildInstructions())
                        .font(.footnote)
                }
            }
        } actions: {
            if showsSettings {
                Button(String(localized: "Open Settings", comment: "Opens the app's page in the Settings app.")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            if viewModel.uiState.isImporting {
                buildPhotoPicker()
                buildImportProgress()
            } else {
                buildEnterKeyButton()
                buildPhotoPicker()
            }
        }
    }

    // MARK: - Import

    private func buildInstructions() -> String {
        viewModel.uiState.isImporting
            ? String(localized: "In Google Authenticator, tap Transfer Accounts › Export Accounts, then scan each QR code it shows.", comment: "Authenticator import scanner: instructions under the viewfinder.")
            : String(localized: "Point the camera at the QR code shown by the service.", comment: "Authenticator scanner: instructions under the viewfinder.")
    }

    @ViewBuilder
    private func buildImportProgress() -> some View {
        VStack(spacing: 8) {
            if let progress = viewModel.uiState.importProgress {
                Text(progress)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityIdentifier("authenticator.scanner.importProgress")
            }
            if viewModel.uiState.canFinishImportEarly {
                Button(String(localized: "Continue with Scanned Codes", comment: "Authenticator import scanner: stop scanning and review the codes of the export read so far.")) {
                    if let result = viewModel.finishImportEarly() {
                        coordinator.showImportPreview(result, source: .googleAuthenticator)
                    }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("authenticator.scanner.finishImport")
            }
        }
    }

    private func handle(_ outcome: AuthenticatorScanOutcome?) {
        switch outcome {
        case .draft(let draft):
            coordinator.showConfirm(draft)
        case .importReady(let result):
            coordinator.showImportPreview(result, source: .googleAuthenticator)
        case .none:
            break
        }
    }

    private func buildEnterKeyButton() -> some View {
        Button {
            coordinator.showManualEntry()
        } label: {
            Label(String(localized: "Enter Key Instead", comment: "Authenticator scanner: switch to typing the setup key."), systemImage: "keyboard")
        }
    }

    private func buildPhotoPicker() -> some View {
        let isReadingPhoto = viewModel.uiState.isReadingPhoto
        return PhotosPicker(selection: $pickedPhoto, matching: .images) {
            if isReadingPhoto {
                ProgressView()
            } else {
                Label(String(localized: "Choose Photo", comment: "Authenticator: read a setup QR code from a picture."), systemImage: "photo")
            }
        }
        .accessibilityIdentifier("authenticator.scanner.choosePhoto")
    }

    private func handlePhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        handle(await viewModel.handlePickedImage(data))
    }
}
