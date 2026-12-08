import Foundation

/// The dashboard a new project starts with, from what it links (plan
/// `projects.md` §5).
///
/// Applied once, when the wizard creates the project. A project whose
/// dashboard is empty afterwards (created before dashboards existed, or
/// emptied by the user) is **not** filled again: its home shows the empty
/// state with "Add Widget", so a dashboard the user cleared stays cleared.
enum ProjectDashboardDefaults {

    /// - Apps on both stores (App Store and Google Play): Current Release
    ///   first, at full width.
    /// - Store apps (App Store or Google Play): In Review and Awaiting
    ///   Release side by side, Recent Reviews below at full width.
    /// - Three store apps or more (a white-label product): Project Apps at
    ///   full width.
    /// - A Firebase project (or app): Stability at full width, showing the
    ///   project's first Firebase project (not pinned, see
    ///   `WidgetScope.firebaseTarget(for:knownNames:)`).
    /// - A repository (GitHub, GitLab, Azure DevOps): CI & Pull Requests at
    ///   full width, last.
    /// - Nothing else (no links): an empty dashboard.
    static func configurations(for items: [LinkedItemRef]) -> [HomeWidgetConfiguration] {
        let services = Set(items.compactMap(\.service))
        let storeApps = Set(items.filter { $0.service == .appStore || $0.service == .googlePlay })
        var widgets: [HomeWidgetConfiguration] = []
        if services.isSuperset(of: [.appStore, .googlePlay]) {
            widgets.append(HomeWidgetConfiguration(kind: .currentRelease, size: .expanded))
        }
        if !storeApps.isEmpty {
            widgets += [
                HomeWidgetConfiguration(kind: .inReview, size: .compact),
                HomeWidgetConfiguration(kind: .awaitingRelease, size: .compact),
                HomeWidgetConfiguration(kind: .recentReviews, size: .expanded)
            ]
        }
        if storeApps.count >= projectAppsThreshold {
            widgets.append(HomeWidgetConfiguration(kind: .projectApps, size: .expanded))
        }
        if services.contains(.firebase) {
            widgets.append(HomeWidgetConfiguration(kind: .firebaseStability, size: .expanded))
        }
        if HomeWidgetKind.codeCI.canBeFed(by: services) {
            widgets.append(HomeWidgetConfiguration(kind: .codeCI, size: .expanded))
        }
        return widgets
    }

    /// Store apps from which a new project starts with Project Apps.
    static let projectAppsThreshold = 3
}
