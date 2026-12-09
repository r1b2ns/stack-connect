import CoreImage
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

// MARK: - Pasteboard

/// Copies a code to the clipboard: local only (never Universal Clipboard) and
/// expiring once the code is useless anyway.
protocol AuthenticatorPasteboardWriting: Sendable {
    func copy(code: String)
}

struct SystemAuthenticatorPasteboard: AuthenticatorPasteboardWriting {

    static let expiration: TimeInterval = 60

    func copy(code: String) {
        Task { @MainActor in
            UIPasteboard.general.setItems(
                [[UTType.plainText.identifier: code]],
                options: [
                    .localOnly: true,
                    .expirationDate: Date().addingTimeInterval(Self.expiration)
                ]
            )
        }
    }
}

// MARK: - QR codes in images

/// Finds the QR code payloads in a picture (Choose photo).
protocol AuthenticatorQRImageDecoding: Sendable {
    func payloads(in imageData: Data) async -> [String]
}

/// One way of finding QR codes in an upright picture.
protocol AuthenticatorQRDetecting: Sendable {
    /// For the logs.
    var name: String { get }
    /// The QR payloads found, in reading order. Throws when the detector
    /// itself can't run (e.g. Vision on the Simulator).
    func detect(in image: CGImage) throws -> [String]
}

/// Vision (`VNDetectBarcodesRequest`): the best reader on device. On the
/// Simulator it can fail with "Could not create inference context".
struct VisionAuthenticatorQRDetector: AuthenticatorQRDetecting {

    let name = "Vision"

    func detect(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        // The image is already upright (see `AuthenticatorQRImageLoader`).
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try handler.perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }
}

/// Core Image (`CIDetector`): the fallback when Vision fails or finds
/// nothing. Runs everywhere, the Simulator included.
struct CoreImageAuthenticatorQRDetector: AuthenticatorQRDetecting {

    let name = "CoreImage"

    func detect(in image: CGImage) throws -> [String] {
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: CIImage(cgImage: image)) ?? []
        return features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }
}

/// Decodes a picked picture into an upright `CGImage`: the EXIF / HEIC
/// orientation is applied, and very large pictures are scaled down so that
/// detection stays fast (dense export codes still decode at that size).
enum AuthenticatorQRImageLoader {

    static let maximumPixelSize = 3000

    static func uprightImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let longestSide = max(width, height)
        guard longestSide > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longestSide, maximumPixelSize)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Reads the QR codes of a picture with Vision, falling back to Core Image
/// when Vision throws or finds no QR code.
struct SystemAuthenticatorQRImageDecoder: AuthenticatorQRImageDecoding {

    private let primary: AuthenticatorQRDetecting
    private let fallback: AuthenticatorQRDetecting

    init(
        primary: AuthenticatorQRDetecting = VisionAuthenticatorQRDetector(),
        fallback: AuthenticatorQRDetecting = CoreImageAuthenticatorQRDetector()
    ) {
        self.primary = primary
        self.fallback = fallback
    }

    func payloads(in imageData: Data) async -> [String] {
        let primary = primary
        let fallback = fallback
        return await Task.detached(priority: .userInitiated) {
            guard let image = AuthenticatorQRImageLoader.uprightImage(from: imageData) else {
                Log.print.error("[Authenticator] The picked picture couldn't be decoded")
                return []
            }
            return Self.payloads(in: image, primary: primary, fallback: fallback)
        }.value
    }

    /// `primary` first; `fallback` when it throws or finds nothing. The
    /// payloads are de-duplicated, in reading order. Never logs a payload.
    static func payloads(
        in image: CGImage,
        primary: AuthenticatorQRDetecting,
        fallback: AuthenticatorQRDetecting
    ) -> [String] {
        for detector in [primary, fallback] {
            do {
                let payloads = unique(try detector.detect(in: image))
                if !payloads.isEmpty {
                    Log.print.info("[Authenticator] \(detector.name, privacy: .public) found \(payloads.count) QR code(s)")
                    return payloads
                }
                Log.print.info("[Authenticator] \(detector.name, privacy: .public) found no QR code")
            } catch {
                Log.print.error("[Authenticator] QR detection with \(detector.name, privacy: .public) failed: \(error.localizedDescription)")
            }
        }
        return []
    }

    private static func unique(_ payloads: [String]) -> [String] {
        var seen = Set<String>()
        return payloads.filter { seen.insert($0).inserted }
    }
}

// MARK: - Connected accounts

/// The connected StackConnect accounts a code can be linked to.
protocol AuthenticatorLinkableAccountsProviding: Sendable {
    func linkableAccounts() async -> [AccountModel]
}

struct StorageAuthenticatorLinkableAccounts: AuthenticatorLinkableAccountsProviding {

    let storage: PersistentStorable

    @MainActor
    init(storage: PersistentStorable? = nil) {
        self.storage = storage ?? SwiftDataStorable.shared
    }

    /// Every stored account (feature flags only gate adding new ones), sorted
    /// by store then name.
    func linkableAccounts() async -> [AccountModel] {
        do {
            let accounts: [AccountModel] = try await storage.fetchAll(AccountModel.self)
            return accounts.sorted {
                ($0.providerType.sortIndex, $0.name.localizedLowercase) < ($1.providerType.sortIndex, $1.name.localizedLowercase)
            }
        } catch {
            Log.print.error("[Authenticator] Failed to load accounts: \(error.localizedDescription)")
            return []
        }
    }
}

private extension ProviderType {
    var sortIndex: Int {
        switch self {
        case .apple:      return 0
        case .googlePlay: return 1
        case .firebase:   return 2
        case .github:     return 3
        case .gitlab:     return 4
        case .azureDevOps: return 5
        }
    }
}

extension AccountModel {
    /// Accounts that sign in with a personal login (Apple ID, Google): the
    /// ones a two-factor code is most likely for (Add › Suggested).
    var isPersonalSignIn: Bool {
        authMethod == .appleIdSignIn || authMethod == .googleSignIn
    }

    /// The issuer a suggested code starts with.
    var suggestedAuthenticatorIssuer: String {
        switch providerType {
        case .apple:                return "Apple ID"
        case .googlePlay, .firebase: return "Google"
        case .github, .gitlab, .azureDevOps: return providerType.displayName
        }
    }
}
