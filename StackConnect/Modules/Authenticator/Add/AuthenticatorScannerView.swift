import PhotosUI
import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorScannerViewFactory {
    static func build(showsCancel: Bool) -> some View {
        AuthenticatorScannerEntry(showsCancel: showsCancel)
    }
}

// MARK: - Entry

private struct AuthenticatorScannerEntry: View {
    @StateObject private var viewModel = AuthenticatorScannerViewModel()
    let showsCancel: Bool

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
            .navigationTitle(String(localized: "Scan QR Code", comment: "Authenticator: add a code by scanning its QR code."))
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
            .trackScreen(.authenticatorScanner)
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
                message: String(localized: "This device has no camera. Choose a photo of the QR code or enter the setup key.", comment: "Authenticator scanner: message on a device without camera."),
                showsSettings: false
            )
        }
    }

    // MARK: - Camera

    private func buildCamera() -> some View {
        ZStack {
            AuthenticatorQRCameraView(isTorchOn: viewModel.uiState.isTorchOn) { payload in
                if let draft = viewModel.handleScanned(payload) {
                    coordinator.showConfirm(draft)
                }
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
                Spacer()
                buildControls()
            }
            .padding()
        }
    }

    @ViewBuilder
    private func buildMessage() -> some View {
        Text(viewModel.uiState.message ?? String(localized: "Point the camera at the QR code shown by the service.", comment: "Authenticator scanner: instructions under the viewfinder."))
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
            buildEnterKeyButton()
                .buttonStyle(.bordered)
                .tint(.white)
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
            Text(viewModel.uiState.message ?? message)
        } actions: {
            if showsSettings {
                Button(String(localized: "Open Settings", comment: "Opens the app's page in the Settings app.")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            buildEnterKeyButton()
            buildPhotoPicker()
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
    }

    private func handlePhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        if let draft = await viewModel.handlePickedImage(data) {
            coordinator.showConfirm(draft)
        }
    }
}
