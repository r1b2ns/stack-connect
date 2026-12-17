import SwiftUI

// MARK: - Navigation

/// A Now widget's full list is pushed on the first tab's `HomeCoordinator`
/// ("See all · N", plan `now-tab.md` §4.1), so the tab bar stays and Back
/// returns to Now. Its cards open the same destinations as on Now
/// (`HomeCoordinator.open(_:storage:)`).
extension HomeCoordinator {

    func navigateToNowWidgetList(kind: NowWidgetKind, newSince: Date?) {
        push(HomeRoute.nowWidgetList(kind: kind, newSince: newSince))
    }

    /// The runs Numbers' Pipelines tile counts, in the full list's style.
    func navigateToNowPipelineRuns() {
        push(HomeRoute.nowPipelineRuns)
    }
}
