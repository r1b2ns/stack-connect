import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol PushOnboardingViewModelProtocol: ObservableObject {
    var uiState: PushOnboardingUiState { get set }

    /// Sends the first `screen_view`. Once.
    func start() async
    func primary() async
    func back()
}

// MARK: - UiState

struct PushOnboardingUiState: Equatable {
    var step: PushOnboardingStep = .live
    let context: PushOnboardingContext

    /// Set once the push pages ended: the onboarding moves on.
    var result: PushOnboardingResult?

    init(context: PushOnboardingContext, step: PushOnboardingStep = .live) {
        self.context = context
        self.step = step
    }

    // MARK: Derived

    var canGoBack: Bool { step.previous != nil && result == nil }

    /// The first page's example, picked by the profile (and, for Other, by
    /// the accounts connected).
    var intro: PushIntroExample { PushOnboardingCatalog.intro(for: context) }

    /// Page 2's alerts, in the profile's order.
    var alerts: [PushAlertExample] { PushOnboardingCatalog.alerts(for: context.profile) }

    var primaryTitle: String {
        switch step {
        case .privacy: return PushOnboardingCopy.seePlans
        default:       return PushOnboardingCopy.continueTitle
        }
    }

    var isPrimaryEnabled: Bool { result == nil }
}

// MARK: - Implementation

/// The push pages' step engine. Every way out ends in `result`, which the
/// onboarding reads to go on to the app lock.
@MainActor
final class PushOnboardingViewModel: PushOnboardingViewModelProtocol {

    @Published var uiState: PushOnboardingUiState

    private let analytics: AnalyticsTracking
    private var hasStarted = false

    init(context: PushOnboardingContext,
         startStep: PushOnboardingStep = .live,
         analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.uiState = PushOnboardingUiState(context: context, step: startStep)
        self.analytics = analytics
    }

    // MARK: Start

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        trackScreen(uiState.step)
        Log.print.info("[PushOnboarding] Started (\(self.uiState.context.profile.rawValue, privacy: .public))")
    }

    // MARK: Buttons

    func primary() async {
        guard uiState.isPrimaryEnabled else { return }
        switch uiState.step {
        case .live, .alerts:
            tap(.onboardingContinue, [AnalyticsParameterKey.page: .int(uiState.step.introPage ?? 0)])
            go(uiState.step == .live ? .alerts : .privacy)
        case .privacy:
            tap(.onboardingContinue, [AnalyticsParameterKey.page: .int(3)])
            go(.paywall)
        case .paywall, .permission, .configure, .applying, .done:
            end(.declined)
        }
    }

    func back() {
        guard uiState.canGoBack, let previous = uiState.step.previous else { return }
        tap(.onboardingBack)
        go(previous)
    }

    // MARK: Helpers

    private func end(_ result: PushOnboardingResult) {
        guard uiState.result == nil else { return }
        Log.print.notice("[PushOnboarding] Ended: \(result.rawValue, privacy: .public)")
        uiState.result = result
    }

    private func go(_ step: PushOnboardingStep) {
        uiState.step = step
        trackScreen(step)
    }

    private func trackScreen(_ step: PushOnboardingStep) {
        guard uiState.result == nil else { return }
        var parameters: [String: AnalyticsValue] = [:]
        if let page = step.introPage {
            parameters[AnalyticsParameterKey.page] = .int(page)
            parameters[AnalyticsParameterKey.profile] = .string(uiState.context.profile.rawValue)
        }
        analytics.track(.screenView(step.analyticsScreen, parameters: parameters))
    }

    private func tap(_ button: AnalyticsButton, _ parameters: [String: AnalyticsValue] = [:]) {
        guard uiState.result == nil else { return }
        analytics.track(.buttonTap(button, on: uiState.step.analyticsScreen, parameters: parameters))
    }
}
