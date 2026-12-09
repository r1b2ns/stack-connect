import SwiftUI

/// The wizard's steps are driven by its ViewModel (the step engine), like the
/// account wizard: there is no route to push. The coordinator owns the way
/// out, so callers only hand over what closing means.
@MainActor
final class ProjectWizardCoordinator: ObservableObject {

    private let onFinish: (UUID?) -> Void

    /// `onFinish`: the wizard closed, with the created (or updated) project's
    /// id, or `nil` when cancelled. The caller dismisses the wizard.
    init(onFinish: @escaping (UUID?) -> Void) {
        self.onFinish = onFinish
    }

    func cancel() {
        onFinish(nil)
    }

    func finish(projectId: UUID) {
        onFinish(projectId)
    }
}
