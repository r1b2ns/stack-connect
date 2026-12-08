import Foundation

/// What `CustomizeWidgetsView` edits: the global Home's widgets
/// (`HomeViewModel`, saved in preferences) or a project's dashboard
/// (`ProjectHomeViewModel`, saved in `ProjectModel.dashboard`).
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
    /// Compact (one column) or expanded (the full width). Offered only when
    /// `widgetCustomization.supportsSizes`.
    func setWidgetSize(id: UUID, to size: HomeWidgetSize)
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
    /// The dashboard lays widgets out by size (a project's 2-column grid):
    /// each active row offers compact / expanded.
    var supportsSizes: Bool
    /// The screen the customize screen tracks as.
    var screen: AnalyticsScreen
}

extension HomeWidgetSize: CaseIterable, Identifiable {
    static var allCases: [HomeWidgetSize] { [.compact, .expanded] }

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact:
            return String(localized: "Small", comment: "Customize Widgets: widget size taking one column of the project dashboard.")
        case .expanded:
            return String(localized: "Large", comment: "Customize Widgets: widget size taking the full width of the project dashboard.")
        }
    }

    var systemImage: String {
        switch self {
        case .compact:  return "square"
        case .expanded: return "rectangle"
        }
    }
}
