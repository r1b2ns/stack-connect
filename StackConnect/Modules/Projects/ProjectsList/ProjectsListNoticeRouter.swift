import Foundation

/// A short message the projects list shows once, as a toast, when it was
/// opened by something that couldn't go further (flag `projects`).
enum ProjectsListNotice: Equatable {
    /// A `stackconnect://project/<id>` link (Spotlight, a widget, another
    /// device) to a project that doesn't exist here.
    case projectNotFound

    var message: String {
        switch self {
        case .projectNotFound:
            return String(localized: "That project no longer exists.", comment: "Projects list: toast shown when a link opened a project that was deleted or doesn't exist on this device.")
        }
    }

    var systemImage: String {
        switch self {
        case .projectNotFound: return "questionmark.folder"
        }
    }
}

/// Hands a notice from the deep link handler to the projects list, which
/// may not exist yet when the link is handled (same pattern as
/// `ReimportRouter`): the list consumes `pending` when it appears.
@MainActor
final class ProjectsListNoticeRouter: ObservableObject {

    static let shared = ProjectsListNoticeRouter()

    @Published var pending: ProjectsListNotice?

    func post(_ notice: ProjectsListNotice) {
        pending = notice
    }

    /// The pending notice, cleared.
    func consume() -> ProjectsListNotice? {
        defer { pending = nil }
        return pending
    }
}
