import Foundation
import SwiftUI

// Settings › Push and the subscription (plan `push-billing.md` A3): what the
// status section shows when the push service doesn't deliver to this device
// (activating a subscription it doesn't know yet, or the paywall), and the
// one-time prompt after the subscription lapsed. Shared by the code host,
// App Store Connect and Google Play screens.

// MARK: - Lapse prompt

/// The subscription lapsed at `lapsedAt`: remove the webhooks, or keep them
/// for 30 days (the relay drops its own hooks then).
struct PushSettingsLapsePrompt: Identifiable, Equatable {
    let lapsedAt: Date
    var id: Date { lapsedAt }
}

/// Which lapse the prompt was shown for: once per lapse.
@MainActor
protocol PushLapsePromptStoring: AnyObject {
    func wasShown(for lapsedAt: Date) -> Bool
    func markShown(for lapsedAt: Date)
}

@MainActor
final class PushLapsePromptStore: PushLapsePromptStoring {

    static let key = "pushSettings.lapsePromptShownAt"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func wasShown(for lapsedAt: Date) -> Bool {
        guard defaults.object(forKey: Self.key) != nil else { return false }
        return defaults.double(forKey: Self.key) == lapsedAt.timeIntervalSince1970
    }

    func markShown(for lapsedAt: Date) {
        defaults.set(lapsedAt.timeIntervalSince1970, forKey: Self.key)
    }
}

// MARK: - Resolver

/// What the screens ask about access to the push service.
@MainActor
protocol PushAccessResolving: AnyObject {
    /// The status section's state for the relay's `status`: ready, activating
    /// (StoreKit has a subscription the relay doesn't know: it is reported
    /// first) or the paywall.
    func status(for status: PushRelayDeviceStatus) async -> PushSettingsStatus
    /// The lapse prompt to show now, once per lapse (marked shown).
    func lapsePrompt(for status: PushRelayDeviceStatus) -> PushSettingsLapsePrompt?
    /// "Remove Webhooks" of the lapse prompt: what the removal screen
    /// (`PushWebhookRemovalView`) runs.
    var webhookRemover: any PushWebhooksRemoving { get }
    /// The subscription flow, from its first page.
    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest
}

@MainActor
final class PushAccessResolver: PushAccessResolving {

    private let entitlement: any PushEntitlementReading
    private let sync: any PushEntitlementSyncing
    private let lapsePrompts: any PushLapsePromptStoring
    private let webhooks: any PushWebhooksRemoving
    private let gate: any PushFeatureGating

    init(entitlement: any PushEntitlementReading, sync: any PushEntitlementSyncing, lapsePrompts: any PushLapsePromptStoring,
         webhooks: any PushWebhooksRemoving, gate: any PushFeatureGating) {
        self.entitlement = entitlement
        self.sync = sync
        self.lapsePrompts = lapsePrompts
        self.webhooks = webhooks
        self.gate = gate
    }

    /// StoreKit (or the DEBUG fake data mode's scripted subscription), the
    /// app's sync and the stored accounts.
    static func live() -> PushAccessResolver {
        let gate = PushSubscriptionGate.live()
        var entitlement: any PushEntitlementReading = StoreKitPushSubscriptionPurchasing()
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            entitlement = scenario.settingsEntitlementReader()
        }
        #endif
        return PushAccessResolver(entitlement: entitlement, sync: PushEntitlementSync.shared, lapsePrompts: PushLapsePromptStore(),
                                  webhooks: PushLapseWebhookRemover(), gate: gate)
    }

    func status(for status: PushRelayDeviceStatus) async -> PushSettingsStatus {
        guard !status.canPush else { return .ready }
        guard await entitlement.currentEntitlement() != nil else {
            return .subscriptionRequired(ownerId: status.ownerId)
        }
        // Subscribed, but the relay hasn't linked it yet: tell it now.
        Log.print.notice("[PushSettings] Subscribed, but push isn't on for this device: reporting the subscription")
        return await sync.report(.activation).canPush ? .ready : .activating(isRetrying: false)
    }

    func lapsePrompt(for status: PushRelayDeviceStatus) -> PushSettingsLapsePrompt? {
        guard !status.canPush, let entitlement = status.entitlement, entitlement.hasLapsed,
              let lapsedAt = entitlement.lapsedAt, !lapsePrompts.wasShown(for: lapsedAt) else { return nil }
        lapsePrompts.markShown(for: lapsedAt)
        return PushSettingsLapsePrompt(lapsedAt: lapsedAt)
    }

    var webhookRemover: any PushWebhooksRemoving { webhooks }

    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest {
        PushSubscriptionFlowRequest(context: await gate.flowContext(origin: .pushSettings))
    }
}

// MARK: - Copy

enum PushSettingsAccessCopy {
    static var activating: String {
        String(localized: "Activating your subscription…",
               comment: "Settings › Push: subscribed, but the push service doesn't deliver to this device yet; a Try Again button follows.")
    }

    static var subscriptionRequired: String {
        String(localized: "Push alerts and Live Activities need StackConnect Push.",
               comment: "Settings › Push: no StackConnect Push subscription; a button to see the plans follows.")
    }

    static var lapseTitle: String {
        String(localized: "Your StackConnect Push subscription ended",
               comment: "Settings › Push: title of the prompt shown once after the push subscription ended.")
    }

    static var lapseMessage: String {
        String(localized: "Remove the webhooks StackConnect added to your repositories and apps, or keep them for 30 days in case you subscribe again.",
               comment: "Settings › Push: message of the prompt shown once after the push subscription ended.")
    }

    static var removeWebhooks: String {
        String(localized: "Remove Webhooks",
               comment: "Settings › Push, prompt after the push subscription ended: removes the webhooks of the repositories and apps.")
    }

    static var keepWebhooks: String {
        String(localized: "Keep for 30 Days",
               comment: "Settings › Push, prompt after the push subscription ended: keeps the webhooks for 30 days.")
    }

    static var tryAgain: String {
        String(localized: "Try Again")
    }
}

// MARK: - Presentation

extension View {
    /// The subscription flow presented by `coordinator` (the status
    /// section's "See plans") and the one-time lapse prompt. `onFlowFinished`
    /// runs once the flow is gone (the screen loads again);
    /// `onLapseAnswer(true)` asks for the webhook removal screen, shown
    /// while `webhookRemoval` is set; `onWebhookRemovalClosed` runs when
    /// its result is closed (the screen loads again).
    func pushSettingsAccess(coordinator: PushSettingsCoordinator, lapsePrompt: PushSettingsLapsePrompt?,
                            onLapseAnswer: @escaping (Bool) -> Void,
                            webhookRemoval: PushWebhookRemovalRequest?,
                            onWebhookRemovalClosed: @escaping () -> Void,
                            onFlowFinished: @escaping () -> Void) -> some View {
        modifier(PushSettingsAccessModifier(coordinator: coordinator, lapsePrompt: lapsePrompt,
                                            onLapseAnswer: onLapseAnswer, onFlowFinished: onFlowFinished))
            .pushWebhookRemovalCover(webhookRemoval, onClosed: onWebhookRemovalClosed)
    }
}

private struct PushSettingsAccessModifier: ViewModifier {

    @ObservedObject var coordinator: PushSettingsCoordinator
    let lapsePrompt: PushSettingsLapsePrompt?
    let onLapseAnswer: (Bool) -> Void
    let onFlowFinished: () -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $coordinator.subscriptionFlow, onDismiss: onFlowFinished) { request in
                PushOnboardingViewFactory.build(context: request.context, startStep: request.startStep) { _ in
                    coordinator.dismissSubscriptionFlow()
                }
            }
            .pushSettingsLapsePrompt(lapsePrompt, onAnswer: onLapseAnswer)
    }
}

extension View {
    /// The one-time prompt after the subscription lapsed: "Remove Webhooks"
    /// answers `true`, "Keep for 30 Days" `false`. Settings › Push and the
    /// provider screens (through `pushSettingsAccess`).
    func pushSettingsLapsePrompt(_ lapsePrompt: PushSettingsLapsePrompt?,
                                 onAnswer: @escaping (Bool) -> Void) -> some View {
        alert(PushSettingsAccessCopy.lapseTitle,
              isPresented: Binding(get: { lapsePrompt != nil }, set: { _ in }),
              presenting: lapsePrompt) { _ in
            Button(PushSettingsAccessCopy.removeWebhooks, role: .destructive) { onAnswer(true) }
                .accessibilityIdentifier("pushSettings.lapse.remove")
            Button(PushSettingsAccessCopy.keepWebhooks, role: .cancel) { onAnswer(false) }
                .accessibilityIdentifier("pushSettings.lapse.keep")
        } message: { _ in
            Text(PushSettingsAccessCopy.lapseMessage)
        }
    }
}
