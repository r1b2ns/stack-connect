import Foundation

/// Single source of truth for the ".scexport" import tutorial.
///
/// The account wizard's import ("How to import?" on its Credentials step)
/// reuses these blocks so the step texts are never duplicated. The content is
/// split into a source-device block and a target-device block, which lets
/// ``TutorialGuideView`` render a per-block share button while still exposing a
/// single combined end-to-end message via ``fullShareText``.
enum ImportTutorial {

    /// Ordered tutorial blocks shown inside ``ImportTutorialView``.
    ///
    /// Two blocks (count > 1) so ``TutorialGuideView`` renders per-block headers
    /// and per-block share affordances.
    static var blocks: [TutorialBlock] {
        [
            TutorialBlock(
                icon: "square.and.arrow.up",
                title: String(localized: "On the source device"),
                steps: [
                    TutorialStep(text: String(localized: "Open StackConnect on the source device")),
                    TutorialStep(
                        text: String(localized: "In Settings › Accounts, open the account and tap Export Account, then set a password.",
                                     comment: "How to import? tutorial, source device: where the export is. Settings, Accounts and Export Account are this app's own labels: use their translations."),
                        detail: String(localized: "Accounts added with Sign in with Google, or imported from a file, can't be exported.",
                                       comment: "How to import? tutorial, source device: which accounts have no export. Sign in with Google is this app's own sign-in option: use its translation.")
                    ),
                    TutorialStep(text: String(localized: "Share the generated .scexport file (AirDrop, Files, email, etc.)"))
                ]
            ),
            TutorialBlock(
                icon: "square.and.arrow.down",
                title: String(localized: "On the target device"),
                steps: [
                    TutorialStep(text: String(localized: "Open StackConnect on the target device (iPhone or iPad).",
                                              comment: "How to import? tutorial, target device: first step.")),
                    TutorialStep(text: String(localized: "Go to Settings › Accounts and tap Import StackConnect Export File (or Add Account › Import from Another Device).",
                                              comment: "How to import? tutorial, target device: where the import is. Settings, Accounts, Import StackConnect Export File, Add Account and Import from Another Device are this app's own labels: use their translations.")),
                    TutorialStep(
                        text: String(localized: "Select the .scexport file and enter the password you set"),
                        // Shown only when the guide has an import handler
                        // (opened from the account wizard); never shared.
                        action: .importFile(title: String(localized: "Choose File"), button: .importTutorialChooseFile)
                    )
                ]
            )
        ]
    }

    /// Combined, end-to-end shareable text.
    ///
    /// A localized header line followed by each block rendered through
    /// ``TutorialGuideView/makeShareText(for:)`` so the per-block share text and
    /// this combined message stay in sync from the same data.
    static var fullShareText: String {
        let header = String(localized: "How to import an account into StackConnect")
        let body = blocks
            .map { TutorialGuideView.makeShareText(for: $0) }
            .joined(separator: "\n\n")
        return "\(header)\n\n\(body)"
    }
}
