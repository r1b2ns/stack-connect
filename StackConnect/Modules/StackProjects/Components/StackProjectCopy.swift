import SwiftUI

/// The Projects texts shared by several screens (flag `projects`).
enum StackProjectCopy {

    static var title: String {
        String(localized: "Projects", comment: "Projects (Home card, list title, split view sidebar item): user-made groups of apps, Firebase projects and repositories.")
    }

    /// The Projects card's and the sidebar's icon.
    static let systemImage = "square.stack.3d.up.fill"
    static let color: Color = .orange

    /// "No projects" for 0: CLDR puts 0 in the "one" plural category in some
    /// languages (pt-BR), which would read "0 projeto".
    static func projectCount(_ count: Int) -> String {
        guard count > 0 else {
            return String(localized: "No projects", comment: "Home's Projects card: shown instead of the project count when there are no projects.")
        }
        return String(localized: "\(count) projects", comment: "Home's Projects card: number of projects.")
    }

    /// "No items" for 0, as `projectCount`.
    static func itemCount(_ count: Int) -> String {
        guard count > 0 else {
            return String(localized: "No items", comment: "Projects: a project, or a store section of a project, has no linked item.")
        }
        return String(localized: "\(count) items", comment: "Projects: number of items (apps, Firebase projects, repositories) linked to a project, or in one of its store sections.")
    }
}
