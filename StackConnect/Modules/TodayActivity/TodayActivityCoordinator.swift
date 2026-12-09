import SwiftUI

// MARK: - Navigation

/// All activity is pushed on the first tab's `HomeCoordinator` from Today's
/// "See all" (plan `today.md` §8). Its rows open the same destinations as
/// Today's cards (`HomeCoordinator.open(_:storage:)`).
extension HomeCoordinator {

    func navigateToTodayActivity(newSince: Date?) {
        push(HomeRoute.todayActivity(newSince: newSince))
    }
}
