import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SupportSheetViewModelProtocol: ObservableObject {
    var uiState: SupportSheetUiState { get }
    /// The sheet is on screen: reports step 1 and loads the prices the
    /// kind shows.
    func onAppear() async
    /// A page dot (1-based step).
    func selectStep(_ step: Int)
    /// The filled button: "Continue" on step 1, the kind's action on step 2.
    func primaryTapped() async
    /// "Not Now", on either step.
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
    /// Real StoreKit prices; empty while loading or when unavailable (the
    /// tiles show only their names).
    var pushPlanPrices: [PushSubscriptionPlan: String] = [:]
    var tipPrices: [TipJarCatalog.Tip: String] = [:]
    /// The primary ran or "Not Now" was tapped: further taps do nothing.
    var isEnding = false

    var isLastStep: Bool { step == Self.stepCount }
    var content: SupportSheetStepContent { SupportSheetCopy.content(kind, step: step) }
    var primaryTitle: String { isLastStep ? SupportSheetCopy.primaryTitle(kind) : SupportSheetCopy.continueTitle }
    var stepLabel: String { SupportSheetCopy.stepLabel(step) }
}

// MARK: - Implementation

/// One support sheet: step 1 explains the project, step 2 is a way to
/// support it. "Continue" moves to step 2; step 2's primary retires the kind
/// (`onPrimary`, whatever happens next) and opens its route; "Not Now"
/// (both steps) ends it (`onNotNow`). The sheet closes (`onClose`) once the
/// route ended.
@MainActor
final class SupportSheetViewModel: SupportSheetViewModelProtocol {

    @Published private(set) var uiState: SupportSheetUiState

    private let router: any SupportSheetRouting
    private let prices: any SupportSheetPriceLoading
    private let analytics: AnalyticsTracking
    private let onNotNow: () -> Void
    private let onPrimary: () -> Void
    private let onClose: () -> Void
    private var didAppear = false
    private var didClose = false

    init(
        kind: SupportSheetKind,
        router: any SupportSheetRouting,
        prices: any SupportSheetPriceLoading,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        onNotNow: @escaping () -> Void,
        onPrimary: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        uiState = SupportSheetUiState(kind: kind)
        self.router = router
        self.prices = prices
        self.analytics = analytics
        self.onNotNow = onNotNow
        self.onPrimary = onPrimary
        self.onClose = onClose
    }

    func onAppear() async {
        guard !didAppear else { return }
        didAppear = true
        Log.print.info("[SupportSheet] Showing \(self.uiState.kind.rawValue, privacy: .public)")
        trackStep()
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
        guard !uiState.isEnding, step != uiState.step else { return }
        uiState.step = step
        trackStep()
    }

    func primaryTapped() async {
        guard !uiState.isEnding else { return }
        let kind = uiState.kind
        guard uiState.isLastStep else {
            analytics.track(.supportSheetTap(.continue, kind: kind, step: uiState.step))
            uiState.step += 1
            trackStep()
            return
        }
        analytics.track(.supportSheetTap(.supportSheetPrimary, kind: kind, step: uiState.step))
        uiState.isEnding = true
        // Retired on the tap, whatever the route does next.
        onPrimary()
        let outcome = await router.open(.primary(of: kind))
        if outcome == .completed {
            close()
        }
    }

    func notNowTapped() {
        guard !uiState.isEnding else { return }
        analytics.track(.supportSheetTap(.notNow, kind: uiState.kind, step: uiState.step))
        uiState.isEnding = true
        onNotNow()
    }

    func presentedFlowDidEnd() {
        guard uiState.isEnding else { return }
        close()
    }

    // MARK: - Private

    /// Once, whichever way the route ended.
    private func close() {
        guard !didClose else { return }
        didClose = true
        onClose()
    }

    private func trackStep() {
        analytics.track(.supportSheetStep(kind: uiState.kind, step: uiState.step))
    }
}
