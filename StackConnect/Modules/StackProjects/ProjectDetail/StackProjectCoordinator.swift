import SwiftUI

/// Presentations of a project screen. Its items open through the enclosing
/// `HomeCoordinator`, so Back returns to the project.
@MainActor
final class StackProjectCoordinator: ObservableObject {

    /// The project editor on screen (sheet), if any.
    @Published var editorMode: StackProjectEditorMode?

    func presentEdit(_ project: StackProject) {
        editorMode = .edit(project)
    }

    func dismissEditor() {
        editorMode = nil
    }
}
