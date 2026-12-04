@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// What the device's camera can do.
enum AuthenticatorCameraDevice {
    /// Whether this device has a camera at all (the Simulator has none).
    static var hasCamera: Bool {
        AVCaptureDevice.default(for: .video) != nil
    }

    /// Whether the camera has a flashlight.
    static var hasTorch: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch ?? false
    }
}

/// Live camera preview that reports every QR code payload it reads
/// (`AVCaptureMetadataOutput`). The session runs while the view is on screen;
/// `isTorchOn` drives the flashlight.
struct AuthenticatorQRCameraView: UIViewRepresentable {

    var isTorchOn: Bool
    let onPayload: (String) -> Void

    func makeUIView(context: Context) -> QRCameraPreviewView {
        let view = QRCameraPreviewView()
        view.capture.onPayload = onPayload
        view.capture.start()
        return view
    }

    func updateUIView(_ uiView: QRCameraPreviewView, context: Context) {
        uiView.capture.onPayload = onPayload
        uiView.capture.setTorch(isTorchOn)
    }

    static func dismantleUIView(_ uiView: QRCameraPreviewView, coordinator: ()) {
        uiView.capture.stop()
    }
}

/// The `AVCaptureVideoPreviewLayer`-backed view of `AuthenticatorQRCameraView`.
final class QRCameraPreviewView: UIView {

    let capture = QRCaptureController()

    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        if let previewLayer = layer as? AVCaptureVideoPreviewLayer {
            previewLayer.session = capture.session
            previewLayer.videoGravity = .resizeAspectFill
        }
    }

    required init?(coder: NSCoder) {
        nil
    }
}

/// Owns the capture session. Every session and device call runs on its own
/// serial queue (Apple's guidance: never on the main thread); payloads are
/// delivered on the main queue.
final class QRCaptureController: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {

    let session = AVCaptureSession()
    /// Set and read on the main thread only.
    var onPayload: ((String) -> Void)?

    private let queue = DispatchQueue(label: "app.stackconnect.authenticator.camera")
    /// Touched on `queue` only.
    private var device: AVCaptureDevice?

    func start() {
        queue.async { [self] in
            if session.inputs.isEmpty {
                configure()
            }
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    func stop() {
        setTorch(false)
        queue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    func setTorch(_ on: Bool) {
        queue.async { [self] in
            guard let device, device.hasTorch, device.torchMode != (on ? .on : .off) else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
            } catch {
                Log.print.error("[Authenticator] Flashlight unavailable: \(error.localizedDescription)")
            }
        }
    }

    /// Runs on `queue`.
    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            Log.print.error("[Authenticator] No camera input available")
            return
        }
        self.device = device
        session.beginConfiguration()
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        session.commitConfiguration()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let payload = metadataObjects
            .compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
            .first
        guard let payload else { return }
        // Delivered on the main queue (`setMetadataObjectsDelegate(_:queue: .main)`).
        MainActor.assumeIsolated {
            onPayload?(payload)
        }
    }
}
