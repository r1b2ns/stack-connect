import SwiftUI

// The pieces Settings › Push › GitHub and Settings › Push › App Store
// Connect share: the Live Activities notice, the relay status and an alert
// category toggle.

/// Live Activities are off for the app: `message`, then Open Settings.
/// Nothing while they're allowed.
struct PushSettingsLiveActivitiesSection: View {
    let isEnabled: Bool
    let message: String
    let onOpenSettings: () -> Void

    var body: some View {
        if !isEnabled {
            Section {
                StackNoteBox(text: message)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                Button(String(localized: "Open Settings", comment: "Settings › Push: opens the app's page in iOS Settings to allow Live Activities."),
                       action: onOpenSettings)
                    .accessibilityIdentifier("pushSettings.openSystemSettings")
            }
        }
    }
}

/// The device on the relay: nothing while ready (or before registering);
/// "Activating your subscription…" with Try Again (subscribed, the relay
/// doesn't know it yet); the paywall's "See plans" without a subscription
/// (with the owner id in DEBUG builds, for the relay's allowlist); or why
/// the relay couldn't be read, with Try Again. Every state has a way out.
struct PushSettingsStatusSection: View {
    let status: PushSettingsStatus
    let showsOwnerId: Bool
    let onCopyOwnerId: (String) -> Void
    var onRetryActivation: () -> Void = {}
    var onSubscribe: () -> Void = {}
    var onRetry: () -> Void = {}

    var body: some View {
        switch status {
        case .loading, .notRegistered, .ready:
            EmptyView()
        case .activating(let isRetrying):
            Section {
                StackNoticeRow(text: PushSettingsAccessCopy.activating)
                Button(action: onRetryActivation) {
                    HStack {
                        Text(PushSettingsAccessCopy.tryAgain)
                        if isRetrying {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isRetrying)
                .accessibilityIdentifier("pushSettings.activating.retry")
            }
        case .subscriptionRequired(let ownerId):
            Section {
                StackNoticeRow(text: PushSettingsAccessCopy.subscriptionRequired)
                Button(PushOnboardingCopy.seePlans, action: onSubscribe)
                    .accessibilityIdentifier("pushSettings.subscribe")
                if showsOwnerId {
                    StackCopyableRow(label: String(localized: "Owner ID", comment: "Settings › Push (debug builds only): this device's owner id on the push service."),
                                     value: ownerId, isMonospaced: true, isStacked: true) {
                        onCopyOwnerId(ownerId)
                    }
                }
            }
        case .unavailable(let message):
            Section {
                PushSettingsWarningLabel(message: message)
                Button(PushSettingsAccessCopy.tryAgain, action: onRetry)
                    .accessibilityIdentifier("pushSettings.status.retry")
            }
        }
    }
}

/// A warning line (orange triangle), for errors under a section or row.
struct PushSettingsWarningLabel: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.orange)
    }
}

/// One alert category: its title and description, disabled while its change
/// is in flight.
struct PushAlertCategoryToggle: View {
    let category: PushAlertCategory
    let isOn: Bool
    let isUpdating: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { onChange($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                Text(category.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(isUpdating)
        .accessibilityIdentifier("pushSettings.alert.\(category.rawValue)")
    }
}

/// No account of the screen's provider (Settings › Push › App Store
/// Connect, › Google Play, › GitHub, › GitLab or › Azure DevOps): the
/// store's tile, "No … Account", why to connect one and "Connect …
/// Account", which opens the account wizard on that provider
/// (`PushSettingsCoordinator.presentWizard(_:)`). Without the button when
/// new accounts of the provider can't be added (its flag is OFF).
struct PushSettingsNoAccountState: View {
    let provider: ProviderType
    let message: String
    let canConnect: Bool
    let onConnect: () -> Void

    var body: some View {
        StackEmptyStateView(
            icon: .provider(provider),
            title: PushSettingsCopy.noAccountTitle(provider),
            message: message,
            actionTitle: canConnect ? PushSettingsCopy.connectAccountButton(provider) : nil,
            identifier: "pushSettings.emptyState.\(provider.rawValue)",
            buttonIdentifier: "pushSettings.emptyState.connect.\(provider.rawValue)",
            action: onConnect
        )
    }
}

extension View {
    /// The account wizard of the no-account empty state
    /// (`PushSettingsCoordinator.wizardEntry`), full screen. `onDismiss`
    /// runs once it is gone, connected or not: the screen loads again, so a
    /// new account shows at once.
    func pushSettingsAccountWizard(coordinator: PushSettingsCoordinator, onDismiss: @escaping () -> Void) -> some View {
        modifier(PushSettingsAccountWizardModifier(coordinator: coordinator, onDismiss: onDismiss))
    }
}

private struct PushSettingsAccountWizardModifier: ViewModifier {

    @ObservedObject var coordinator: PushSettingsCoordinator
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $coordinator.wizardEntry, onDismiss: onDismiss) { entry in
                AccountWizardViewFactory.build(entry: entry, source: .pushSettings) {
                    coordinator.dismissWizard()
                }
            }
    }
}
