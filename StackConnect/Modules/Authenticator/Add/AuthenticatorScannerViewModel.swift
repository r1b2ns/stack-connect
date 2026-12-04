import AVFoundation
import Foundation

// MARK: - Camera permission

enum AuthenticatorCameraAccess: Equatable {
    case undetermined
    case authorized
    case denied
    /// No camera on this device (Simulator, some Macs).
    case unavailable
}

protocol AuthenticatorCameraAuthorizing: Sendable {
    var hasCamera: Bool { get }
    func currentAccess() -> AuthenticatorCameraAccess
    func requestAccess() async -> Bool
}

struct SystemAuthenticatorCameraAuthorization: AuthenticatorCameraAuthorizing {

    var hasCamera: Bool { AuthenticatorCameraDevice.hasCamera }

    func currentAccess() -> AuthenticatorCameraAccess {
        guard hasCamera else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:            return .authorized
        case .notDetermined:         return .undetermined
        case .denied, .restricted:   return .denied
        @unknown default:            return .denied
        }
    }

    func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }
}

// MARK: - QR payloads

/// Turns QR payloads (camera or photo) into a draft, or the reason they
/// can't be added.
enum AuthenticatorQRPayloadResolver {

    enum Outcome: Equatable {
        case draft(AuthenticatorDraft)
        case failure(String)
    }

    /// The first payload that parses wins; otherwise the first payload's error.
    static func resolve(_ payloads: [String]) -> Outcome {
        guard !payloads.isEmpty else {
            return .failure(String(localized: "No QR code was found in this picture.", comment: "Authenticator: Choose photo found no QR code."))
        }
        var firstError: Error?
        for payload in payloads {
            do {
                return .draft(try OTPAuthURIParser.parse(payload))
            } catch {
                firstError = firstError ?? error
            }
        }
        return .failure(OTPAuthURIParser.message(for: firstError ?? OTPAuthURIParser.ParseError.notOTPAuth))
    }
}

// MARK: - Protocol

@MainActor
protocol AuthenticatorScannerViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorScannerUiState { get set }
    func checkCameraAccess() async
    /// A payload read by the camera: the draft to confirm, or `nil` (the
    /// message is shown on the viewfinder).
    func handleScanned(_ payload: String) -> AuthenticatorDraft?
    func handlePickedImage(_ data: Data) async -> AuthenticatorDraft?
    func toggleTorch()
}

// MARK: - UiState

struct AuthenticatorScannerUiState {
    var cameraAccess: AuthenticatorCameraAccess = .undetermined
    var isTorchOn = false
    var hasTorch = false
    /// Why the last code read can't be added.
    var message: String?
    var isReadingPhoto = false
}

// MARK: - Implementation

@MainActor
final class AuthenticatorScannerViewModel: AuthenticatorScannerViewModelProtocol {

    @Published var uiState = AuthenticatorScannerUiState()

    private let camera: AuthenticatorCameraAuthorizing
    private let imageDecoder: AuthenticatorQRImageDecoding
    private let hasTorch: () -> Bool
    /// The camera reads the same code many times a second: one message per code.
    private var lastRejectedPayload: String?
    /// A valid code was read: later reads (same frame burst) are ignored.
    private var hasAccepted = false

    init(
        camera: AuthenticatorCameraAuthorizing = SystemAuthenticatorCameraAuthorization(),
        imageDecoder: AuthenticatorQRImageDecoding = VisionAuthenticatorQRImageDecoder(),
        hasTorch: @escaping () -> Bool = { AuthenticatorCameraDevice.hasTorch }
    ) {
        self.camera = camera
        self.imageDecoder = imageDecoder
        self.hasTorch = hasTorch
    }

    func checkCameraAccess() async {
        var access = camera.currentAccess()
        if access == .undetermined {
            access = await camera.requestAccess() ? .authorized : .denied
        }
        uiState.cameraAccess = access
        uiState.hasTorch = access == .authorized && hasTorch()
        Log.print.info("[Authenticator] Camera access: \(String(describing: access), privacy: .public)")
    }

    func handleScanned(_ payload: String) -> AuthenticatorDraft? {
        guard !hasAccepted, payload != lastRejectedPayload else { return nil }
        switch AuthenticatorQRPayloadResolver.resolve([payload]) {
        case .draft(let draft):
            hasAccepted = true
            uiState.message = nil
            uiState.isTorchOn = false
            return draft
        case .failure(let message):
            lastRejectedPayload = payload
            uiState.message = message
            return nil
        }
    }

    func handlePickedImage(_ data: Data) async -> AuthenticatorDraft? {
        uiState.isReadingPhoto = true
        defer { uiState.isReadingPhoto = false }
        switch AuthenticatorQRPayloadResolver.resolve(await imageDecoder.payloads(in: data)) {
        case .draft(let draft):
            uiState.message = nil
            return draft
        case .failure(let message):
            uiState.message = message
            return nil
        }
    }

    func toggleTorch() {
        guard uiState.hasTorch else { return }
        uiState.isTorchOn.toggle()
    }
}
