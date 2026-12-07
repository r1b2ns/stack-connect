import SwiftUI

enum AppDetailRoute: Hashable {}

/// Presentations of the App Detail. Pushes go through the enclosing
/// `HomeCoordinator`.
final class AppDetailCoordinator: MainCoordinatorProtocol {
    @Published var path = NavigationPath()

    /// The account wizard over the App Detail, or `nil`.
    @Published var wizardEntry: AccountWizardEntry?

    /// Opens the account wizard on App Store Connect's team API key form:
    /// the way to Analytics for an account added with email and password
    /// (`AccountFeature.analyticsReports`). The new key account sits next to
    /// the email and password one. The `.addApiKey` entry never offers email
    /// and password (the person already has that account).
    func presentAddApiKey() {
        Log.print.info("[AppDetail] Presenting the account wizard on the API key form")
        wizardEntry = .addApiKey
    }

    func dismissWizard() {
        wizardEntry = nil
    }
}
