import SwiftUI

/// Presented sheet that explains the end-to-end `.scexport` import flow.
///
/// Hosts ``TutorialGuideView`` inside a `Form` (the component renders a
/// `Section` and must live in a `Form`/`List`). The toolbar
/// adds a single combined-text `ShareLink` on top of the per-block shares the
/// guide already provides, plus a Done button that dismisses the sheet.
///
/// With `onImportFile` (the account wizard's import), the last step gets a
/// "Choose File" button that hands over to the caller, which closes the sheet
/// and then opens its own `.scexport` picker.
struct ImportTutorialView: View {

    /// "Choose File" on the last step; the button is hidden when `nil`.
    var onImportFile: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TutorialGuideView(
                    label: String(localized: "How to import?"),
                    systemImage: "questionmark.circle",
                    blocks: ImportTutorial.blocks,
                    caption: String(localized: "Use the share button to send these steps to whoever is importing the account."),
                    // The sheet title already says "How to import?": show the
                    // steps right away instead of a lone collapsed row.
                    isCollapsible: false,
                    trackingScreen: .importTutorial,
                    onImportFile: onImportFile
                )
            }
            .navigationTitle(String(localized: "How to import?"))
            .trackScreen(.importTutorial)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Done"), button: .done, on: .importTutorial) {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    ShareLink(item: ImportTutorial.fullShareText) {
                        Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}
