import SwiftUI

/// Sheets of a project's services.
enum ProjectServicesSheet: Identifiable, Hashable {
    /// The wizard's linking step, to link more items.
    case addLinks

    var id: String {
        switch self {
        case .addLinks: return "addLinks"
        }
    }
}

/// Module-local navigation state of a project's services: the linking sheet
/// and the delete confirmation. Leaving the screen after a deletion is the
/// view's own `dismiss`, so only this stack pops.
@MainActor
final class ProjectServicesCoordinator: ObservableObject {

    @Published var sheet: ProjectServicesSheet?
    @Published var isConfirmingDelete = false

    func presentAddLinks() {
        sheet = .addLinks
    }

    func dismissSheet() {
        sheet = nil
    }

    func confirmDelete() {
        isConfirmingDelete = true
    }
}
