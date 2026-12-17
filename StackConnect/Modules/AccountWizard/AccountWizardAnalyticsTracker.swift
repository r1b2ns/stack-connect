import Foundation
import StackProtocols

/// The account wizard's analytics: forwards every event to `base`, adding to
/// the wizard's own events where it was opened from (`source`) and the
/// store's catalog name (`provider`: app_store_connect, google_play, …, as
/// the onboarding spells it). `kind` is left as it was, so older reports
/// keep working.
///
/// A decorator, so the engines the wizard embeds (`AddAccountViewModel`,
/// `AppleIdSignInViewModel`, `CodeHostConnectionViewModel`) and the
/// `.trackScreen` of its steps (through `\.analytics`) need no change.
/// Enriched: `create_account`, `google_sign_in`, `apple_id_sign_in`,
/// `account_wizard_finished`, and the `screen_view`s of `account_wizard_*`
/// screens. A `source` already on an event is kept.
@MainActor
final class AccountWizardAnalyticsTracker: AnalyticsTracking {

    /// The `action_name`s enriched.
    static let enrichedActions: Set<String> = [
        AnalyticsAction.createAccount.rawValue,
        AnalyticsAction.googleSignIn.rawValue,
        AnalyticsAction.appleIdSignIn.rawValue,
        AnalyticsAction.accountWizardFinished.rawValue
    ]
    /// The prefix of the wizard's screens (`account_wizard_type` …
    /// `account_wizard_done`).
    static let screenPrefix = "account_wizard"

    let base: AnalyticsTracking
    let source: AccountWizardSource
    /// The store chosen in the wizard, for events without a `kind` of their
    /// own (`apple_id_sign_in`, the step `screen_view`s). Set once the wizard
    /// is built.
    var currentProvider: @MainActor () -> ProviderType? = { nil }

    init(base: AnalyticsTracking, source: AccountWizardSource) {
        self.base = base
        self.source = source
    }

    var isEnabled: Bool { base.isEnabled }

    func setEnabled(_ enabled: Bool) {
        base.setEnabled(enabled)
    }

    func track(_ event: AnalyticsEvent) {
        base.track(enriched(event))
    }

    /// `event` with `source` and `provider` when it is one of the wizard's.
    func enriched(_ event: AnalyticsEvent) -> AnalyticsEvent {
        guard isWizardEvent(event) else { return event }
        var parameters = event.parameters
        if parameters[AnalyticsParameterKey.source] == nil {
            parameters[AnalyticsParameterKey.source] = .string(source.rawValue)
        }
        if parameters[AnalyticsParameterKey.provider] == nil, let provider = provider(of: event) {
            parameters[AnalyticsParameterKey.provider] = .string(provider.onboardingAnalyticsValue)
        }
        return AnalyticsEvent(name: event.name, parameters: parameters)
    }

    // MARK: Private

    private func isWizardEvent(_ event: AnalyticsEvent) -> Bool {
        switch event.name {
        case AnalyticsEventName.action:
            guard case .string(let action)? = event.parameters[AnalyticsParameterKey.actionName] else { return false }
            return Self.enrichedActions.contains(action)
        case AnalyticsEventName.screenView:
            guard case .string(let screen)? = event.parameters[AnalyticsParameterKey.screenName] else { return false }
            return screen.hasPrefix(Self.screenPrefix)
        default:
            return false
        }
    }

    /// The event's own `kind` (a `ProviderType` raw value) wins; else the
    /// store chosen in the wizard.
    private func provider(of event: AnalyticsEvent) -> ProviderType? {
        if case .string(let kind)? = event.parameters[AnalyticsParameterKey.kind], let provider = ProviderType(rawValue: kind) {
            return provider
        }
        return currentProvider()
    }
}
