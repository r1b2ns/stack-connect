import Foundation
import StackProtocols

/// One Add Account wizard session, as `account_wizard_finished` reports it
/// when the wizard closes: what was chosen, how far it got, how many attempts
/// were made and why the last one failed.
///
/// Only fixed values: the store, the method, the step, counts and the
/// `AnalyticsFailure` of the last failed attempt — never names, keys, IDs or
/// anything typed.
struct AccountWizardSession: Equatable {
    /// The last kind chosen (or named by the entry).
    private(set) var kind: AccountWizardKind?
    /// The last method chosen (or the kind's only one).
    private(set) var method: AccountWizardMethod?
    /// The furthest step reached, in the template's order.
    private(set) var furthestStep: AccountWizardStep?
    /// The done screen was shown at least once.
    private(set) var reachedDone = false
    /// Create / sign-in / import attempts, successful or not.
    private(set) var attempts = 0
    /// At least one account was added or imported.
    private(set) var succeeded = false
    /// Why the last failed attempt failed.
    private(set) var lastFailure: AnalyticsFailure?
    /// `account_wizard_finished` was sent.
    var isReported = false

    /// Follows the wizard's state (kind, method, step, done screen).
    mutating func note(_ state: AccountWizardUiState) {
        if let chosen = state.kind?.kind { kind = chosen }
        if let chosen = state.method { method = chosen }
        if state.isFinished {
            reachedDone = true
            if state.result?.isReconnect == false { succeeded = true }
        }
        let order = AccountWizardStep.allCases
        if let current = order.firstIndex(of: state.step),
           furthestStep.flatMap({ order.firstIndex(of: $0) }).map({ current > $0 }) ?? true {
            furthestStep = state.step
        }
    }

    /// One attempt: `nil` when it added an account, else why it failed.
    mutating func record(_ failure: AnalyticsFailure?) {
        attempts += 1
        if let failure {
            lastFailure = failure
        } else {
            succeeded = true
        }
    }

    var result: AnalyticsResult { succeeded ? .success : .cancelled }

    /// The `last_step` value: the done screen once reached, else the furthest
    /// step's screen.
    var lastStepScreen: AnalyticsScreen? {
        reachedDone ? .accountWizardDone : furthestStep?.analyticsScreen
    }

    /// The `auth_method` value of a wizard method.
    static func authMethodValue(of method: AccountWizardMethod) -> String {
        switch method {
        case .teamApiKey, .individualApiKey, .serviceAccount: return AccountAuthMethod.keyFile.analyticsValue
        case .googleSignIn:            return AccountAuthMethod.googleSignIn.analyticsValue
        case .appleIdSignIn:           return AccountAuthMethod.appleIdSignIn.analyticsValue
        case .scexportFile:            return "import"
        case .accessToken:             return AccountAuthMethod.accessToken.analyticsValue
        }
    }

    /// The extra parameters of the Cancel `button_tap`: whether anything was
    /// entered, and the attempts bucketed (`"0"`, `"1"`, `"2"`, `"3+"`), to
    /// tell "had no key" from "gave up after an error".
    func cancelParameters(hasInput: Bool) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.hasInput: .bool(hasInput),
            AnalyticsParameterKey.attempts: .string(AnalyticsSmallCountBucket.value(for: attempts))
        ]
    }

    /// `account_wizard_finished`, without a screen (the wizard is closing).
    var event: AnalyticsEvent {
        var parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.attempts: .int(attempts)
        ]
        if case .provider(let provider)? = kind {
            parameters[AnalyticsParameterKey.kind] = .string(provider.rawValue)
        }
        if let method {
            parameters[AnalyticsParameterKey.authMethod] = .string(Self.authMethodValue(of: method))
            if let keyType = method.appleKeyType {
                let value: AnalyticsKeyType = keyType == .team ? .team : .individual
                parameters[AnalyticsParameterKey.keyType] = .string(value.rawValue)
            }
        }
        if let lastStepScreen {
            parameters[AnalyticsParameterKey.lastStep] = .string(lastStepScreen.rawValue)
        }
        if !succeeded, let lastFailure {
            parameters.merge(lastFailure.parameters) { _, new in new }
        }
        return .action(.accountWizardFinished, on: nil, result: result, parameters: parameters)
    }
}
