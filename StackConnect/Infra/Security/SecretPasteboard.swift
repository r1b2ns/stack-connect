import Foundation
import UIKit
import UniformTypeIdentifiers

/// How a secret is put on the clipboard.
struct SecretPasteboardOptions: Equatable, Sendable {
    /// Never synced to the user's other devices (Universal Clipboard).
    let isLocalOnly: Bool
    /// When the system clears the clipboard item on its own.
    let expirationDate: Date

    /// How long a copied credential stays on the clipboard.
    static let lifetime: TimeInterval = 120

    /// Local only, expiring `lifetime` after `now`.
    static func credential(now: Date) -> SecretPasteboardOptions {
        SecretPasteboardOptions(isLocalOnly: true, expirationDate: now.addingTimeInterval(lifetime))
    }
}

/// Puts a secret (an API key, a token) on the clipboard with `options`.
@MainActor
protocol SecretPasteboardWriting {
    func copy(_ text: String, options: SecretPasteboardOptions)
}

struct SystemSecretPasteboard: SecretPasteboardWriting {

    func copy(_ text: String, options: SecretPasteboardOptions) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [
                .localOnly: options.isLocalOnly,
                .expirationDate: options.expirationDate
            ]
        )
    }
}

