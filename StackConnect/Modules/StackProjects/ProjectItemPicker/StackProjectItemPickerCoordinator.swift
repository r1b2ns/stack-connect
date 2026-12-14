import SwiftUI

/// Presentations of the "Link Items" picker: the account wizard of its
/// "Add Account" row, full screen over the picker (which keeps its selection
/// underneath).
@MainActor
final class StackProjectItemPickerCoordinator: ObservableObject {

    /// The wizard on screen, if any.
    @Published var wizardEntry: AccountWizardEntry?

    func presentAddAccount() {
        wizardEntry = .chooseKind
    }

    func dismissWizard() {
        wizardEntry = nil
    }
}
