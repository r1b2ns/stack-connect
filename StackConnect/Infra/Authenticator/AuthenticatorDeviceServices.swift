import Foundation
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

struct VisionAuthenticatorQRImageDecoder: AuthenticatorQRImageDecoding {

    func payloads(in imageData: Data) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: imageData), let cgImage = image.cgImage else { return [] }
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
            do {
                try handler.perform([request])
            } catch {
                Log.print.error("[Authenticator] QR detection failed: \(error.localizedDescription)")
                return []
            }
            return (request.results ?? []).compactMap(\.payloadStringValue)
        }.value
    }
}

// MARK: - Connected accounts

/// The connected StackConnect accounts a code can be linked to.
protocol AuthenticatorLinkableAccountsProviding: Sendable {
    func linkableAccounts() async -> [AccountModel]
}

struct StorageAuthenticatorLinkableAccounts: AuthenticatorLinkableAccountsProviding {

    let storage: PersistentStorable
    let featureFlags: FeatureFlags

    @MainActor
    init(storage: PersistentStorable? = nil, featureFlags: FeatureFlags = .shared) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.featureFlags = featureFlags
    }

    /// Visible accounts (hidden stores left out), sorted by store then name.
    func linkableAccounts() async -> [AccountModel] {
        do {
            let accounts = featureFlags.visibleAccounts(try await storage.fetchAll(AccountModel.self))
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
        }
    }
}
