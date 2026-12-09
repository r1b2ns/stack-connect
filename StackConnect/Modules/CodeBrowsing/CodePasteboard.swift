import UIKit

/// Puts text on the general pasteboard (a commit's SHA). `UIPasteboard`
/// is the Mac's pasteboard too when the iPad app runs on a Mac ("Designed
/// for iPad"), so one implementation serves both.
protocol CodePasteboardWriting: Sendable {
    func copy(_ text: String)
}

struct SystemCodePasteboard: CodePasteboardWriting {
    func copy(_ text: String) {
        Task { @MainActor in
            UIPasteboard.general.string = text
        }
    }
}
