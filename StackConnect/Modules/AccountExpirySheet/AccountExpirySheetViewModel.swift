import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AccountExpirySheetViewModelProtocol: ObservableObject {
    var uiState: AccountExpirySheetUiState { get }
    /// The sheet is on screen: reports step 1 (once).
    func onAppear()
    /// A page dot (1-based step): back to a step seen already; a step not
    /// reached yet is ignored, so step 1 can't be skipped.
    func selectStep(_ step: Int)
    /// The filled button: "Continue" on step 1, "Re-import File" on step 2.
    func primaryTapped() async
    /// "Not Now", on step 2 only (ignored on step 1, which has none).
    func notNowTapped()
}

// MARK: - UiState

struct AccountExpirySheetUiState: Equatable {
    static let stepCount = 2

    let subject: AccountExpirySubject
    /// 1 or 2.
    var step = 1
    /// The furthest step shown: the dots can only go back to it.
    var furthestStep = 1
    /// Re-import or "Not Now" was tapped: further taps do nothing.
    var isEnding = false

    var kind: AccountExpiryKind { subject.kind }
    var isLastStep: Bool { step == Self.stepCount }
    var content: AccountExpirySheetStepContent { AccountExpirySheetCopy.content(subject, step: step) }
    var primaryTitle: String { isLastStep ? AccountExpirySheetCopy.reimportTitle : AccountExpirySheetCopy.continueTitle }
    /// "Not Now" on the last step only, like the support sheets; `nil` hides it.
    var secondaryTitle: String? { isLastStep ? AccountExpirySheetCopy.notNow : nil }
    var stepLabel: String { AccountExpirySheetCopy.stepLabel(step) }
}

/// How an account expiry sheet ended (analytics `account_expiry_outcome`
/// `outcome`). Catalog values only.
enum AccountExpirySheetOutcome: String, Equatable, Sendable {
    /// "Re-import File": the accounts list opens on the account's re-import.
    case reimportOpened = "reimport_opened"
    /// "Not Now" on step 2.
    case notNow = "not_now"
}

// MARK: - Implementation

/// The account expiry sheet: step 1 says which account expired (or expires
/// within a day), step 2 asks to re-import its file. "Continue" (step 1's
/// only button) moves to step 2; "Re-import File" closes the sheet and opens
/// the account's re-import (the same deep link the Home alerts used); "Not
/// Now" closes it.
///
/// Analytics: a `screen_view` per step the first time it is reached, every
/// button, and how it ended (`account_expiry_outcome`), all with `kind` and
/// never the account's name or id. A forced DEBUG presentation tags every
/// event `forced=true`.
@MainActor
final class AccountExpirySheetViewModel: AccountExpirySheetViewModelProtocol {

    @Published private(set) var uiState: AccountExpirySheetUiState

    private let router: any AccountExpirySheetRouting
    private let analytics: AnalyticsTracking
    private let isForced: Bool
    private let onClose: () -> Void
    private var didAppear = false

    init(
        subject: AccountExpirySubject,
        router: any AccountExpirySheetRouting,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        isForced: Bool = false,
        onClose: @escaping () -> Void
    ) {
        uiState = AccountExpirySheetUiState(subject: subject)
        self.router = router
        self.analytics = analytics
        self.isForced = isForced
        self.onClose = onClose
    }

    func onAppear() {
        guard !didAppear else { return }
        didAppear = true
        track(.accountExpirySheetStep(kind: uiState.kind, step: 1))
    }

    func selectStep(_ step: Int) {
        let step = min(max(step, 1), AccountExpirySheetUiState.stepCount)
        guard !uiState.isEnding, step != uiState.step, step <= uiState.furthestStep else { return }
        uiState.step = step
    }

    func primaryTapped() async {
        guard !uiState.isEnding else { return }
        let kind = uiState.kind
        guard uiState.isLastStep else {
            track(.accountExpirySheetTap(.continue, kind: kind, step: uiState.step))
            uiState.step += 1
            if uiState.step > uiState.furthestStep {
                uiState.furthestStep = uiState.step
                track(.accountExpirySheetStep(kind: kind, step: uiState.step))
            }
            return
        }
        track(.accountExpirySheetTap(.reimport, kind: kind, step: uiState.step))
        uiState.isEnding = true
        end(.reimportOpened)
        // After the sheet started closing: the re-import is presented from
        // the accounts list, which can't show over this sheet.
        await router.open(.reimport(accountId: uiState.subject.accountId))
    }

    func notNowTapped() {
        guard !uiState.isEnding, uiState.isLastStep else { return }
        track(.accountExpirySheetTap(.notNow, kind: uiState.kind, step: uiState.step))
        uiState.isEnding = true
        end(.notNow)
    }

    // MARK: - Private

    private func end(_ outcome: AccountExpirySheetOutcome) {
        Log.print.info("[AccountExpiry] \(self.uiState.kind.rawValue, privacy: .public) sheet ended: \(outcome.rawValue, privacy: .public)")
        track(.accountExpirySheetOutcome(kind: uiState.kind, outcome: outcome))
        onClose()
    }

    /// Every event of the sheet; a forced presentation adds `forced=true`.
    private func track(_ event: AnalyticsEvent) {
        guard isForced else {
            analytics.track(event)
            return
        }
        var parameters = event.parameters
        parameters[AnalyticsParameterKey.forced] = .bool(true)
        analytics.track(AnalyticsEvent(name: event.name, parameters: parameters))
    }
}
