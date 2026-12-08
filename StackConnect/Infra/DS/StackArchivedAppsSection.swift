import SwiftUI

/// Last section of an account's list: an "Archived Apps ›" row, like Notes'
/// "Recently Deleted". It replaces the bottom toolbar's "Archived" button,
/// which on iOS 26 was drawn over the tab bar (HIG: no bottom toolbar
/// together with a tab bar).
///
/// Used by the App Store (`AppListView`) and Google Play
/// (`GooglePlayAppListView`) app lists, and with its own title and
/// identifier by the code host repository list (`CodeRepositoryListView`,
/// "Archived Repositories"); the caller does the navigation.
/// For an empty list (no row to sit under) use `StackArchivedAppsButton`.
struct StackArchivedAppsSection: View {

    /// UI test hook shared by the row and the empty-state button of the app
    /// lists.
    static let accessibilityIdentifier = "appList.archivedApps"

    let screen: AnalyticsScreen
    let title: String
    let accessibilityIdentifier: String
    let action: () -> Void

    /// - Parameters:
    ///   - title: the row's title; "Archived Apps" by default.
    ///   - accessibilityIdentifier: the UI test hook; the app lists' by default.
    init(
        screen: AnalyticsScreen,
        title: String = String(localized: "Archived Apps"),
        accessibilityIdentifier: String = StackArchivedAppsSection.accessibilityIdentifier,
        action: @escaping () -> Void
    ) {
        self.screen = screen
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        Section {
            StackTrackedButton(.archivedApps, on: screen, action: action) {
                StackListRow(
                    icon: "archivebox.fill",
                    iconColor: .gray,
                    title: title
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }
}

/// "Archived Apps" for a list's empty state (`ContentUnavailableView`
/// actions): with every item archived it is the only way to reach them.
struct StackArchivedAppsButton: View {

    let screen: AnalyticsScreen
    let title: String
    let accessibilityIdentifier: String
    let action: () -> Void

    /// - Parameters:
    ///   - title: the button's title; "Archived Apps" by default.
    ///   - accessibilityIdentifier: the UI test hook; the app lists' by default.
    init(
        screen: AnalyticsScreen,
        title: String = String(localized: "Archived Apps"),
        accessibilityIdentifier: String = StackArchivedAppsSection.accessibilityIdentifier,
        action: @escaping () -> Void
    ) {
        self.screen = screen
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        StackTrackedButton(.archivedApps, on: screen, action: action) {
            Label(title, systemImage: "archivebox")
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
