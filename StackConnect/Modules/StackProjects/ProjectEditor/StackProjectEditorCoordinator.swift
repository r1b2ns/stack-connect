import SwiftUI

/// Routes inside the project editor sheet.
enum StackProjectEditorRoute: Hashable {
    /// "Link Items": every linkable item of every account.
    case linkItems
}

/// The project editor sheet's own stack (the sheet sits outside the Home
/// stack, so it pushes its picker here).
@MainActor
final class StackProjectEditorCoordinator: ObservableObject {
    @Published var path = NavigationPath()
    /// The "Project Icon" sheet is up.
    @Published var isShowingIconPicker = false

    func showLinkItems() {
        path.append(StackProjectEditorRoute.linkItems)
    }

    func showIconPicker() {
        isShowingIconPicker = true
    }

    func dismissIconPicker() {
        isShowingIconPicker = false
    }
}
