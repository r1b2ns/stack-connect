import SwiftUI

// MARK: - Navigation

/// The Revenue screen is pushed on the enclosing `HomeCoordinator` (the App
/// Detail's and the Google Play App Detail's Revenue rows, the revenue
/// alerts' `stackconnect://revenue/…` link). From it, "Turn On Revenue
/// Alerts" pushes the account's push settings there too.
extension HomeCoordinator {

    func navigateToRevenue(_ target: RevenueTarget) {
        push(HomeRoute.revenue(target))
    }
}

/// Presentations of the Revenue screen: the account wizard on the API key
/// form ("Add API Key" of an Apple ID account).
final class RevenueCoordinator: MainCoordinatorProtocol {
    @Published var path = NavigationPath()

    /// The account wizard over the Revenue screen, or `nil`.
    @Published var wizardEntry: AccountWizardEntry?

    /// Revenue alerts need an App Store Connect API key: the wizard's team
    /// API key form (the new key account sits next to the Apple ID one).
    func presentAddApiKey() {
        Log.print.info("[Revenue] Presenting the account wizard on the API key form")
        wizardEntry = .addApiKey
    }

    func dismissWizard() {
        wizardEntry = nil
    }
}
