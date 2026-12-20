import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SupportSheetViewModelProtocol: ObservableObject {
    var uiState: SupportSheetUiState { get }
    /// The sheet is on screen: reports the presentation (once) and loads the
    /// prices the kind shows.
    func onAppear() async
    /// A page dot (1-based step): back to a step seen already; a step not
    /// reached yet is ignored, so step 1 can't be skipped.
    func selectStep(_ step: Int)
    /// The filled button: "Continue" on step 1, the kind's action on step 2.
    func primaryTapped() async
    /// "Not Now", on step 2 only (ignored on step 1, which has none).
    func notNowTapped()
    /// The flow presented over the sheet (Push plans, tip jar) closed.
    func presentedFlowDidEnd()
}

// MARK: - UiState

struct SupportSheetUiState: Equatable {
    static let stepCount = 2

    let kind: SupportSheetKind
    /// 1 or 2.
    var step = 1
    /// The furthest step shown: the dots can only go back to it.
    var furthestStep = 1
    /// Real StoreKit prices; empty while loading or when unavailable (the
    /// tiles show only their names).
    var pushPlanPrices: [PushSubscriptionPlan: String] = [:]
    var tipPrices: [TipJarCatalog.Tip: String] = [:]
    /// The primary ran or "Not Now" was tapped: further taps do nothing.
    var isEnding = false

    var isLastStep: Bool { step == Self.stepCount }
    var content: SupportSheetStepContent { SupportSheetCopy.content(kind, step: step) }
    var primaryTitle: String { isLastStep ? SupportSheetCopy.primaryTitle(kind) : SupportSheetCopy.continueTitle }
    /// "Not Now" on the last step only (decision D1, reversed 2026-12-20:
    /// everyone reads both steps); `nil` hides it.
    var secondaryTitle: String? { isLastStep ? SupportSheetCopy.notNow : nil }
    var stepLabel: String { SupportSheetCopy.stepLabel(step) }
}

// MARK: - Implementation

/// One support sheet: step 1 explains the project, step 2 is a way to
/// support it. "Continue" (step 1's only button) moves to step 2; step 2's
/// primary retires the kind (`onPrimary`, whatever happens next) and opens
/// its route; "Not Now" (step 2 only) ends it (`onNotNow`). The sheet closes
/// (`onClose`) once the route ended.
///
/// Analytics: the presentation once (step 1 `screen_view` with its
/// counters), step 2 the first time it is reached, every button, and how
/// the primary's route ended (`support_sheet_outcome`). A forced DEBUG
/// presentation tags every event `forced=true`.
@MainActor
final class SupportSheetViewModel: SupportSheetViewModelProtocol {

    @Published private(set) var uiState: SupportSheetUiState

    private let router: any SupportSheetRouting
    private let prices: any SupportSheetPriceLoading
    private let analytics: AnalyticsTracking
    private let context: SupportSheetPresentationContext
    private let onNotNow: () -> Void
    private let onPrimary: () -> Void
    private let onClose: () -> Void
    private var didAppear = false
    private var didClose = false
    private var didReportOutcome = false

    init(
        kind: SupportSheetKind,
        router: any SupportSheetRouting,
        prices: any SupportSheetPriceLoading,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        context: SupportSheetPresentationContext,
        onNotNow: @escaping () -> Void,
        onPrimary: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        uiState = SupportSheetUiState(kind: kind)
        self.router = router
        self.prices = prices
        self.analytics = analytics
        self.context = context
        self.onNotNow = onNotNow
        self.onPrimary = onPrimary
        self.onClose = onClose
    }

    func onAppear() async {
        guard !didAppear else { return }
        didAppear = true
        Log.print.info("[SupportSheet] Showing \(self.uiState.kind.rawValue, privacy: .public)")
        track(.supportSheetShown(kind: uiState.kind, context: context))
        switch uiState.kind {
        case .pushPlan:
            uiState.pushPlanPrices = await prices.pushPlanPrices()
        case .tipJar:
            uiState.tipPrices = await prices.tipPrices()
        case .openSource, .gitHubStar, .appStoreRating:
            break
        }
    }

    func selectStep(_ step: Int) {
        let step = min(max(step, 1), SupportSheetUiState.stepCount)
        guard !uiState.isEnding, step != uiState.step, step <= uiState.furthestStep else { return }
        // Only steps seen already: no `screen_view` again.
        uiState.step = step
    }

    func primaryTapped() async {
        guard !uiState.isEnding else { return }
        let kind = uiState.kind
        guard uiState.isLastStep else {
            track(.supportSheetTap(.continue, kind: kind, step: uiState.step))
            uiState.step += 1
            if uiState.step > uiState.furthestStep {
                uiState.furthestStep = uiState.step
                track(.supportSheetStep(kind: kind, step: uiState.step))
            }
            return
        }
        track(.supportSheetTap(.supportSheetPrimary, kind: kind, step: uiState.step))
        uiState.isEnding = true
        // Retired on the tap, whatever the route does next.
        onPrimary()
        switch await router.open(.primary(of: kind)) {
        case .completed(let result):
            reportOutcome(result)
            close()
        case .presented:
            break
        }
    }

    func notNowTapped() {
        // Step 1 has no "Not Now": everyone reads both steps.
        guard !uiState.isEnding, uiState.isLastStep else { return }
        track(.supportSheetTap(.notNow, kind: uiState.kind, step: uiState.step))
        uiState.isEnding = true
        onNotNow()
    }

    func presentedFlowDidEnd() {
        guard uiState.isEnding else { return }
        if let result = router.presentedFlowResult {
            reportOutcome(result)
        }
        close()
    }

    // MARK: - Private

    /// Once, whichever way the route ended.
    private func close() {
        guard !didClose else { return }
        didClose = true
        onClose()
    }

    /// Once per presentation.
    private func reportOutcome(_ result: SupportSheetRouteResult) {
        guard !didReportOutcome else { return }
        didReportOutcome = true
        Log.print.info("[SupportSheet] \(self.uiState.kind.rawValue, privacy: .public) primary ended: \(result.rawValue, privacy: .public)")
        track(.supportSheetOutcome(kind: uiState.kind, outcome: result))
    }

    /// Every event of the sheet; a forced presentation adds `forced=true`.
    private func track(_ event: AnalyticsEvent) {
        guard context.isForced else {
            analytics.track(event)
            return
        }
        var parameters = event.parameters
        parameters[AnalyticsParameterKey.forced] = .bool(true)
        analytics.track(AnalyticsEvent(name: event.name, parameters: parameters))
    }
}
