import SwiftUI

/// Sheets of a project's home.
enum ProjectHomeSheet: Identifiable, Hashable {
    /// Customize Widgets, on the project's dashboard.
    case customize

    var id: String {
        switch self {
        case .customize: return "customize"
        }
    }
}

/// Module-local navigation state of a project's home: its sheets. Pushes
/// (the project's services, the screens its widgets open) go through the
/// `HomeCoordinator` of the environment, so they land on the same stack.
@MainActor
final class ProjectHomeCoordinator: ObservableObject {

    @Published var sheet: ProjectHomeSheet?

    func presentCustomize() {
        sheet = .customize
    }

    func dismissSheet() {
        sheet = nil
    }
}
