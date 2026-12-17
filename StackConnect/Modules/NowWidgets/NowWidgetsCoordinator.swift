import SwiftUI

// MARK: - Navigation

/// The Widgets gallery of Now is a sheet over Now (plan `now-tab.md` §4),
/// opened by Now's top-right button, edit mode's + and the empty state's
/// "Add Widgets".
extension HomeCoordinator {

    func presentNowWidgets(source: NowWidgetsSource) {
        nowWidgetsRequest = NowWidgetsRequest(source: source)
    }

    func dismissNowWidgets() {
        nowWidgetsRequest = nil
    }
}
