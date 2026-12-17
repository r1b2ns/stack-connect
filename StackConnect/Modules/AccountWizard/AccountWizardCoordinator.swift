import SwiftUI

/// The wizard's steps are driven by its ViewModel (the step engine): there is
/// no route to push. The coordinator owns the sheets around the steps and the
/// way out, so callers only hand over what closing means.
@MainActor
final class AccountWizardCoordinator: ObservableObject {

    /// The `.scexport` file picker of an import.
    @Published var isShowingFileImporter = false
    /// "How to import?".
    @Published var isShowingImportTutorial = false
    /// "Choose File" was tapped in "How to import?": the picker opens once
    /// the sheet is gone (presenting it while the sheet dismisses collides).
    private(set) var opensFileImporterAfterTutorial = false

    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func presentFileImporter() {
        isShowingFileImporter = true
    }

    func presentImportTutorial() {
        isShowingImportTutorial = true
    }

    /// "Choose File" in "How to import?": closes the sheet; the picker
    /// follows in `importTutorialDidDismiss()`.
    func chooseFileFromImportTutorial() {
        opensFileImporterAfterTutorial = true
        isShowingImportTutorial = false
    }

    /// The sheet's `onDismiss`: opens the picker if "Choose File" closed it.
    func importTutorialDidDismiss() {
        guard opensFileImporterAfterTutorial else { return }
        opensFileImporterAfterTutorial = false
        presentFileImporter()
    }

    /// Cancel, or "View in List" on the done screen. The caller dismisses the
    /// wizard; the lists reload on `AccountsChange`.
    func close() {
        onClose()
    }
}
