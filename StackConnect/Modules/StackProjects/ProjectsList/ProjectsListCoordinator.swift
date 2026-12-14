import SwiftUI

/// Presentations of the projects list. Navigation to a project goes through
/// the enclosing `HomeCoordinator` (`HomeRoute.stackProject`).
@MainActor
final class ProjectsListCoordinator: ObservableObject {

    /// The project editor on screen (sheet), if any.
    @Published var editorMode: StackProjectEditorMode?

    func presentCreate() {
        editorMode = .create
    }

    func dismissEditor() {
        editorMode = nil
    }
}
