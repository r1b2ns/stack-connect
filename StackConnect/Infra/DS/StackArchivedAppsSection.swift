import SwiftUI

/// Last section of an account's list: a "Hidden Apps ›" row, like Notes'
/// "Recently Deleted". It replaces the bottom toolbar's "Archived" button,
/// which on iOS 26 was drawn over the tab bar (HIG: no bottom toolbar
/// together with a tab bar).
///
/// Used by the App Store (`AppListView`) and Google Play
/// (`GooglePlayAppListView`) app lists, and with its own title and
/// identifier by the code host repository list (`CodeRepositoryListView`,
/// "Hidden Repositories"); the caller does the navigation.
/// For an empty list (no row to sit under) use `StackArchivedAppsButton`.
struct StackArchivedAppsSection<ExtraRows: View>: View {

    /// UI test hook shared by the row and the empty-state button of the app
    /// lists.
    static var accessibilityIdentifier: String { StackArchivedAppsSectionIdentifier.value }

    let screen: AnalyticsScreen
    let title: String
    let accessibilityIdentifier: String
    let action: () -> Void
    /// Rows under the hidden one, in the same section (the repository list's
    /// "Not Imported Repositories").
    private let extraRows: ExtraRows

    /// - Parameters:
    ///   - title: the row's title; "Hidden Apps" by default.
    ///   - accessibilityIdentifier: the UI test hook; the app lists' by default.
    ///   - extraRows: rows under the hidden one, in the same section.
    init(
        screen: AnalyticsScreen,
        title: String = StackHideAction.hiddenAppsTitle,
        accessibilityIdentifier: String = StackArchivedAppsSectionIdentifier.value,
        action: @escaping () -> Void,
        @ViewBuilder extraRows: () -> ExtraRows
    ) {
        self.screen = screen
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
        self.extraRows = extraRows()
    }

    var body: some View {
        Section {
            StackTrackedButton(.archivedApps, on: screen, action: action) {
                StackListRow(
                    icon: StackHideAction.hiddenSystemImage,
                    iconColor: .gray,
                    title: title
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier(accessibilityIdentifier)
            extraRows
        }
    }
}

extension StackArchivedAppsSection where ExtraRows == EmptyView {
    /// The hidden row alone.
    init(
        screen: AnalyticsScreen,
        title: String = StackHideAction.hiddenAppsTitle,
        accessibilityIdentifier: String = StackArchivedAppsSectionIdentifier.value,
        action: @escaping () -> Void
    ) {
        self.init(screen: screen, title: title, accessibilityIdentifier: accessibilityIdentifier, action: action) {
            EmptyView()
        }
    }
}

/// The app lists' UI test hook of the "Hidden Apps" row and button (outside
/// the generic section: a static stored property can't live in a generic type).
enum StackArchivedAppsSectionIdentifier {
    static let value = "appList.archivedApps"
}

/// "Hidden Apps" for a list's empty state (`ContentUnavailableView`
/// actions): with every item hidden it is the only way to reach them.
struct StackArchivedAppsButton: View {

    let screen: AnalyticsScreen
    let title: String
    let accessibilityIdentifier: String
    let action: () -> Void

    /// - Parameters:
    ///   - title: the button's title; "Hidden Apps" by default.
    ///   - accessibilityIdentifier: the UI test hook; the app lists' by default.
    init(
        screen: AnalyticsScreen,
        title: String = StackHideAction.hiddenAppsTitle,
        accessibilityIdentifier: String = StackArchivedAppsSectionIdentifier.value,
        action: @escaping () -> Void
    ) {
        self.screen = screen
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        StackTrackedButton(.archivedApps, on: screen, action: action) {
            Label(title, systemImage: StackHideAction.hiddenSystemImage)
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
