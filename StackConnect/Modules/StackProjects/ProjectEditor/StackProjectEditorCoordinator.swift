import SwiftUI

/// Routes inside the project editor sheet.
enum StackProjectEditorRoute: Hashable {
    /// "Link Items": every linkable item of every account.
    case linkItems
    /// "Push": the push settings of the project's items, by provider.
    case pushSettings(ProjectPushSettingsScope)
    /// A provider row of the project's push settings: that provider's push
    /// settings limited to the project's items.
    case scopedPushSettings(ScopedPushSettingsDestination)
}

/// The project editor sheet's own stack (the sheet sits outside the Home
/// stack, so it pushes its picker and its push settings here).
@MainActor
final class StackProjectEditorCoordinator: ObservableObject, ScopedPushSettingsNavigating {
    @Published var path = NavigationPath()
    /// The "Project Icon" sheet is up.
    @Published var isShowingIconPicker = false

    /// The push settings gate of the sheet's stack: the subscription is
    /// verified before "Push" opens (the flow shows over the sheet).
    let pushGate: PushDestinationGate
    private let systemSettings: SystemSettingsOpening

    init(pushGate: PushDestinationGate? = nil, systemSettings: SystemSettingsOpening = SystemSettingsOpener()) {
        self.pushGate = pushGate ?? PushDestinationGate()
        self.systemSettings = systemSettings
    }

    func showLinkItems() {
        path.append(StackProjectEditorRoute.linkItems)
    }

    func showIconPicker() {
        isShowingIconPicker = true
    }

    func dismissIconPicker() {
        isShowingIconPicker = false
    }

    /// "Push": the project's push settings once the subscription is
    /// verified (else the subscription flow, then the screen if subscribed).
    @discardableResult
    func showPushSettings(_ scope: ProjectPushSettingsScope) -> Task<Void, Never> {
        pushGate.open { [weak self] in
            self?.path.append(StackProjectEditorRoute.pushSettings(scope))
        }
    }

    // MARK: - ScopedPushSettingsNavigating

    /// A provider row: on the sheet's stack (the project's screen was only
    /// reachable past the gate).
    @discardableResult
    func openScopedPushSettings(_ destination: ScopedPushSettingsDestination) -> Task<Void, Never>? {
        path.append(StackProjectEditorRoute.scopedPushSettings(destination))
        return nil
    }

    func openSystemSettings() {
        systemSettings.openSystemSettings()
    }

    func openNotificationSettings() {
        systemSettings.openNotificationSettings()
    }
}
