import Foundation

extension Notification.Name {
    /// The Home's widget layout was replaced outside the Home (the
    /// onboarding's profile preset): the Home reads it again.
    static let homeWidgetsDidChange = Notification.Name("StackConnect.homeWidgetsDidChange")
}

/// Writes the widgets the Home starts with. The user customizes them later
/// in Customize Widgets as usual.
@MainActor
protocol OnboardingHomePresetApplying: AnyObject {
    func apply(_ kinds: [HomeWidgetKind])
}

/// Replaces the Home's saved layout (`HomeViewModel.widgetsStorageKey`) and
/// tells the Home. The Firebase widgets are saved without a project: the Home
/// pins the first Firebase project it knows once one is synced.
@MainActor
final class OnboardingHomePreset: OnboardingHomePresetApplying {

    private let preferences: KeyStorable
    private let notificationCenter: NotificationCenter

    init(preferences: KeyStorable = UserDefaultsStorable(), notificationCenter: NotificationCenter = .default) {
        self.preferences = preferences
        self.notificationCenter = notificationCenter
    }

    func apply(_ kinds: [HomeWidgetKind]) {
        let configurations = Self.configurations(for: kinds)
        preferences.setObject(configurations, forKey: HomeViewModel.widgetsStorageKey)
        notificationCenter.post(name: .homeWidgetsDidChange, object: nil)
        Log.print.info("[Onboarding] Home preset applied with \(configurations.count) widgets")
    }

    /// One widget per kind, in order, none pinned yet.
    static func configurations(for kinds: [HomeWidgetKind]) -> [HomeWidgetConfiguration] {
        var seen = Set<HomeWidgetKind>()
        return kinds
            .filter { seen.insert($0).inserted }
            .map { HomeWidgetConfiguration(kind: $0) }
    }
}
