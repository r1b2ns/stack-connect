import Foundation

/// What `CustomizeWidgetsView` edits: the global Home's widgets
/// (`HomeViewModel`, saved in preferences).
@MainActor
protocol WidgetCustomizing: ObservableObject {
    /// What the customize screen shows.
    var widgetCustomization: WidgetCustomizationState { get }
    /// Adds a widget that needs no Firebase project (Firebase Analytics kinds
    /// go through `addFirebaseWidget(_:project:)`).
    func addWidget(_ kind: HomeWidgetKind)
    /// Adds a Firebase Analytics widget pinned to `project`.
    func addFirebaseWidget(_ kind: HomeWidgetKind, project: HomeWidgetFirebaseTarget)
    /// Reads the Firebase projects a Firebase Analytics widget can pin into
    /// `widgetCustomization.firebaseProjects` (stored data only, no network).
    func loadFirebaseWidgetProjects() async
    func removeWidget(id: UUID)
    func moveWidgets(from source: IndexSet, to destination: Int)
    /// The gallery: kinds that can still be added.
    func availableWidgetKinds() -> [HomeWidgetKind]
}

/// The customize screen's content.
struct WidgetCustomizationState {
    /// The active widgets, in order.
    var widgets: [HomeWidgetConfiguration]
    /// The Firebase projects a Firebase Analytics widget can pin.
    var firebaseProjects: [HomeWidgetFirebaseTarget]
    /// At least one Firebase account is stored (explains why the Firebase
    /// widgets can't be added yet).
    var hasFirebaseAccounts: Bool
    /// The screen the customize screen tracks as.
    var screen: AnalyticsScreen
}

// MARK: - Gallery

/// One section of the Customize Widgets gallery: the addable kinds of one
/// account category.
struct WidgetGallerySection: Identifiable, Equatable {
    let category: AccountCategory
    let kinds: [HomeWidgetKind]

    var id: AccountCategory { category }

    /// The kinds added straight away.
    var simpleKinds: [HomeWidgetKind] { kinds.filter { !$0.requiresFirebaseProject } }
    /// The kinds that pin a Firebase project, picked when they are added.
    var firebaseProjectKinds: [HomeWidgetKind] { kinds.filter(\.requiresFirebaseProject) }
}

enum WidgetGallery {
    /// `available` grouped by account category, in `AccountCategory.allCases`
    /// order (Stores, Analytics, Code), each keeping `available`'s order;
    /// categories with nothing to add are left out.
    static func sections(for available: [HomeWidgetKind]) -> [WidgetGallerySection] {
        AccountCategory.allCases.compactMap { category in
            let kinds = available.filter { $0.category == category }
            return kinds.isEmpty ? nil : WidgetGallerySection(category: category, kinds: kinds)
        }
    }
}

extension AccountCategory {
    /// The Customize Widgets gallery's section of the category.
    var widgetGalleryTitle: String {
        switch self {
        case .stores:
            return String(localized: "Stores", comment: "Customize Widgets: section of the widgets about App Store Connect and Google Play apps.")
        case .growth:
            return String(localized: "Analytics")
        case .code:
            return String(localized: "Code", comment: "Accounts lists and account wizard: the section of the code host accounts (GitHub, GitLab, Azure DevOps).")
        }
    }
}
