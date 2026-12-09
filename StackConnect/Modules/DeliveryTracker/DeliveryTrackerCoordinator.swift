import SwiftUI

// MARK: - Navigation

/// The delivery tracker is pushed on the first tab's `HomeCoordinator`
/// (Today's delivery cards, plan `today.md` §8). From it, the CI stage opens
/// the run detail and "Open in TestFlight" the build in the app; the store
/// consoles and the code host open in the browser.
extension HomeCoordinator {

    func navigateToDeliveryTracker(delivery: Delivery, account: AccountModel) {
        push(HomeRoute.deliveryTracker(delivery: delivery, account: account))
    }
}
