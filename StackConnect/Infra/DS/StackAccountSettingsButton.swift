import SwiftUI

/// The gear at the top of every account content screen (apps, projects,
/// repositories): opens the account's settings (`HomeRoute.accountDetail`)
/// through the enclosing `HomeCoordinator`.
struct StackAccountSettingsButton: View {

    /// UI tests: the gear of an account content screen.
    static let accessibilityIdentifier = "accountSettingsButton"

    let account: AccountModel
    /// The screen the `account_settings` tap is reported on.
    let screen: AnalyticsScreen

    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        StackTrackedButton(.accountSettings, on: screen) {
            homeCoordinator.navigateToAccountDetail(account)
        } label: {
            Image(systemName: "gearshape")
        }
        .accessibilityLabel(String(localized: "Account Settings"))
        .accessibilityIdentifier(Self.accessibilityIdentifier)
    }
}

/// `StackAccountSettingsButton` as the trailing item of a navigation bar.
struct StackAccountSettingsToolbarItem: ToolbarContent {

    let account: AccountModel
    let screen: AnalyticsScreen

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            StackAccountSettingsButton(account: account, screen: screen)
        }
    }
}
