import SwiftUI

/// Screens of Projects pushed on the `HomeCoordinator` stack the module is
/// shown in (the Projects tab), through `HomeRoute`.
enum ProjectsRoute: Hashable {
    /// One project's home (dashboard, releases).
    case project(id: UUID)
    /// One project's linked services (opened from its home).
    case services(id: UUID)
}

/// Sheets of the projects list.
enum ProjectsListSheet: Identifiable, Hashable {
    /// The new project wizard.
    case create
    /// The groups of the "apps without a project" card.
    case suggestions
    /// The new project wizard, prefilled from a group of the card.
    case createFrom(SuggestionGroup)

    var id: String {
        switch self {
        case .create:      return "create"
        case .suggestions: return "suggestions"
        case .createFrom(let group):
            return "createFrom.\(group.origin.item.accountId ?? "").\(group.origin.item.itemIdentifier ?? "")"
        }
    }
}

/// Module-local navigation state of the projects list: its sheets. Pushes go
/// through the `HomeCoordinator` from the environment
/// (`navigateToProjects(_:)`), so they land on the Projects tab's stack (and
/// on the split view's middle column, whose routes open in the detail column).
@MainActor
final class ProjectsListCoordinator: ObservableObject {

    @Published var sheet: ProjectsListSheet?

    func presentCreate() {
        sheet = .create
    }

    func presentSuggestions() {
        sheet = .suggestions
    }

    /// Replaces the suggestions sheet with the wizard, prefilled from `group`.
    func presentCreate(from group: SuggestionGroup) {
        sheet = .createFrom(group)
    }

    func dismissSheet() {
        sheet = nil
    }
}

// MARK: - HomeCoordinator

extension HomeCoordinator {
    func navigateToProjects(_ route: ProjectsRoute) {
        switch route {
        case .project(let id):
            push(HomeRoute.project(id: id))
        case .services(let id):
            push(HomeRoute.projectServices(id: id))
        }
    }
}
