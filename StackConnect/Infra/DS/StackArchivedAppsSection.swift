import SwiftUI

/// Last section of an account's app list: an "Archived Apps ›" row, like
/// Notes' "Recently Deleted". It replaces the bottom toolbar's "Archived"
/// button, which on iOS 26 was drawn over the tab bar (HIG: no bottom
/// toolbar together with a tab bar).
///
/// Used by the App Store (`AppListView`) and Google Play
/// (`GooglePlayAppListView`) app lists; the caller does the navigation.
/// For an empty list (no row to sit under) use `StackArchivedAppsButton`.
struct StackArchivedAppsSection: View {

    /// UI test hook shared by the row and the empty-state button.
    static let accessibilityIdentifier = "appList.archivedApps"

    let screen: AnalyticsScreen
    let action: () -> Void

    var body: some View {
        Section {
            StackTrackedButton(.archivedApps, on: screen, action: action) {
                StackListRow(
                    icon: "archivebox.fill",
                    iconColor: .gray,
                    title: String(localized: "Archived Apps")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier(Self.accessibilityIdentifier)
        }
    }
}

/// "Archived Apps" for an app list's empty state (`ContentUnavailableView`
/// actions): with every app archived it is the only way to reach them.
struct StackArchivedAppsButton: View {

    let screen: AnalyticsScreen
    let action: () -> Void

    var body: some View {
        StackTrackedButton(.archivedApps, on: screen, action: action) {
            Label(String(localized: "Archived Apps"), systemImage: "archivebox")
        }
        .accessibilityIdentifier(StackArchivedAppsSection.accessibilityIdentifier)
    }
}
