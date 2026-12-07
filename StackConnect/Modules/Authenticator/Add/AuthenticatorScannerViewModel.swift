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

/// Turns QR payloads (camera or photo) into a draft, a Google Authenticator
/// export code, or the reason they can't be added.
enum AuthenticatorQRPayloadResolver {

    enum Outcome: Equatable {
        case draft(AuthenticatorDraft)
        /// An `otpauth-migration://` export code (Google Authenticator).
        case migration(GoogleAuthenticatorMigrationBatch)
        case failure(String)
    }

    /// The first payload that parses wins; otherwise the first payload's error.
    static func resolve(_ payloads: [String]) -> Outcome {
        guard !payloads.isEmpty else {
            return .failure(noCodeMessage)
        }
        var firstFailure: String?
        for payload in payloads {
            if GoogleAuthenticatorMigrationParser.isMigrationURI(payload) {
                do {
                    return .migration(try GoogleAuthenticatorMigrationParser.parse(payload))
                } catch {
                    firstFailure = firstFailure ?? GoogleAuthenticatorMigrationParser.message(for: error)
                }
                continue
            }
            do {
                return .draft(try OTPAuthURIParser.parse(payload))
            } catch {
                firstFailure = firstFailure ?? OTPAuthURIParser.message(for: error)
            }
        }
        return .failure(firstFailure ?? OTPAuthURIParser.message(for: OTPAuthURIParser.ParseError.notOTPAuth))
    }

    static var noCodeMessage: String {
        String(localized: "No QR code was found in this picture.", comment: "Authenticator: Choose photo found no QR code.")
    }
}

// MARK: - Mode and outcome

/// What the scanner reads.
enum AuthenticatorScannerMode: Hashable {
    /// One setup QR code (`otpauth://`). An export code read here switches
    /// to importing.
    case add
    /// Google Authenticator export codes (`otpauth-migration://`), several
    /// for a big export.
    case googleImport
}

/// What a read QR code leads to.
enum AuthenticatorScanOutcome: Equatable {
    /// A setup code to confirm.
    case draft(AuthenticatorDraft)
    /// Every code of an export was read: the import preview.
    case importReady(AuthenticatorImportResult)
}

// MARK: - Protocol

@MainActor
protocol AuthenticatorScannerViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorScannerUiState { get set }
    func checkCameraAccess() async
    /// A payload read by the camera: where to go next, or `nil` (keep
    /// scanning; a message or the import progress is shown on the viewfinder).
    func handleScanned(_ payload: String) -> AuthenticatorScanOutcome?
    func handlePickedImage(_ data: Data) async -> AuthenticatorScanOutcome?
    /// "Continue with Scanned Codes": the codes of an export read so far.
    func finishImportEarly() -> AuthenticatorImportResult?
    func toggleTorch()
}

// MARK: - UiState

struct AuthenticatorScannerUiState {
    var mode: AuthenticatorScannerMode = .add
    var cameraAccess: AuthenticatorCameraAccess = .undetermined
    var isTorchOn = false
    var hasTorch = false
    /// Why the last code read can't be added.
    var message: String?
    var isReadingPhoto = false
    /// Export codes read so far / in the export (0 before the first).
    var importScannedCount = 0
    var importTotalCount = 0

    /// Importing a Google Authenticator export (chosen, or an export code
    /// was read while adding).
    var isImporting: Bool { mode == .googleImport || importTotalCount > 0 }

    /// "2 of 3 codes scanned", once a multi-code export has started.
    var importProgress: String? {
        guard importTotalCount > 1, importScannedCount > 0 else { return nil }
        return String(localized: "\(importScannedCount) of \(importTotalCount) codes scanned", comment: "Authenticator import scanner: progress through the QR codes of a Google Authenticator export.")
    }

    /// Some, not all, codes of the export were read.
    var canFinishImportEarly: Bool {
        importScannedCount > 0 && importScannedCount < importTotalCount
    }

    var title: String {
        isImporting
            ? String(localized: "Import from Google Authenticator", comment: "Authenticator: import the codes of a Google Authenticator export.")
            : String(localized: "Scan QR Code", comment: "Authenticator: add a code by scanning its QR code.")
    }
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
    /// A valid code (or a whole export) was read: later reads are ignored.
    private var hasAccepted = false
    private var collector = GoogleAuthenticatorBatchCollector()

    /// `seed`: an export code already read (Add › Choose Photo).
    init(
        mode: AuthenticatorScannerMode = .add,
        seed: GoogleAuthenticatorMigrationBatch? = nil,
        camera: AuthenticatorCameraAuthorizing = SystemAuthenticatorCameraAuthorization(),
        imageDecoder: AuthenticatorQRImageDecoding = SystemAuthenticatorQRImageDecoder(),
        hasTorch: @escaping () -> Bool = { AuthenticatorCameraDevice.hasTorch }
    ) {
        self.camera = camera
        self.imageDecoder = imageDecoder
        self.hasTorch = hasTorch
        uiState.mode = mode
        if let seed {
            _ = collector.add(seed)
            updateImportProgress()
        }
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

    func handleScanned(_ payload: String) -> AuthenticatorScanOutcome? {
        guard !hasAccepted, payload != lastRejectedPayload else { return nil }
        return process([payload])
    }

    func handlePickedImage(_ data: Data) async -> AuthenticatorScanOutcome? {
        uiState.isReadingPhoto = true
        defer { uiState.isReadingPhoto = false }
        let payloads = await imageDecoder.payloads(in: data)
        guard !hasAccepted else { return nil }
        guard !payloads.isEmpty else {
            uiState.message = AuthenticatorQRPayloadResolver.noCodeMessage
            return nil
        }
        return process(payloads)
    }

    func finishImportEarly() -> AuthenticatorImportResult? {
        guard !hasAccepted, collector.scannedCount > 0 else { return nil }
        hasAccepted = true
        uiState.isTorchOn = false
        Log.print.info("[Authenticator] Export import finished early (\(self.collector.scannedCount) of \(self.collector.batchSize) codes)")
        return collector.result
    }

    func toggleTorch() {
        guard uiState.hasTorch else { return }
        uiState.isTorchOn.toggle()
    }

    // MARK: - Private

    private func process(_ payloads: [String]) -> AuthenticatorScanOutcome? {
        let exportCodes = payloads.filter(GoogleAuthenticatorMigrationParser.isMigrationURI)
        if !exportCodes.isEmpty {
            return collect(exportCodes)
        }
        if uiState.isImporting {
            lastRejectedPayload = payloads.first
            uiState.message = String(localized: "This isn't a Google Authenticator export code.", comment: "Authenticator import scanner: a QR code that isn't an otpauth-migration export code was read.")
            return nil
        }
        switch AuthenticatorQRPayloadResolver.resolve(payloads) {
        case .draft(let draft):
            hasAccepted = true
            uiState.message = nil
            uiState.isTorchOn = false
            return .draft(draft)
        case .migration:
            return nil // export codes were handled above
        case .failure(let message):
            lastRejectedPayload = payloads.first
            uiState.message = message
            return nil
        }
    }

    private func collect(_ exportCodes: [String]) -> AuthenticatorScanOutcome? {
        var failure: String?
        var addedAny = false
        for payload in exportCodes {
            do {
                let batch = try GoogleAuthenticatorMigrationParser.parse(payload)
                switch collector.add(batch) {
                case .added:
                    addedAny = true
                    Log.print.info("[Authenticator] Export code \(batch.batchIndex + 1) of \(batch.batchSize) read")
                case .alreadyScanned:
                    break
                case .differentExport:
                    lastRejectedPayload = payload
                    failure = String(localized: "This code is from a different export. Continue with the codes already scanned, or cancel and start again.", comment: "Authenticator import scanner: a QR code of another Google Authenticator export was read; it is ignored.")
                }
            } catch {
                lastRejectedPayload = payload
                failure = GoogleAuthenticatorMigrationParser.message(for: error)
            }
        }
        updateImportProgress()
        if collector.isComplete {
            hasAccepted = true
            uiState.message = nil
            uiState.isTorchOn = false
            return .importReady(collector.result)
        }
        if let failure {
            uiState.message = failure
        } else if addedAny {
            uiState.message = nil
        }
        return nil
    }

    private func updateImportProgress() {
        guard collector.hasStarted else { return }
        uiState.importScannedCount = collector.scannedCount
        uiState.importTotalCount = collector.batchSize
    }
}
