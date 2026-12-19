import Foundation

/// Whether a support sheet kind may show now. Kinds that need nothing are
/// always eligible; `pushPlan` and `tipJar` ask the seams below.
@MainActor
protocol SupportSheetEligibilityProviding: AnyObject {
    func isEligible(_ kind: SupportSheetKind) async -> Bool
}

/// `pushPlan`: iOS 17.2+, no StackConnect Push subscription, the push prompt
/// after an update already shown.
@MainActor
protocol PushPlanEligibilityProviding: AnyObject {
    func isPushPlanEligible() async -> Bool
}

/// `tipJar`: never tipped, no active subscription.
@MainActor
protocol TipJarEligibilityProviding: AnyObject {
    var isTipJarEligible: Bool { get }
}

/// Composes the per-kind seams.
@MainActor
final class SupportSheetEligibility: SupportSheetEligibilityProviding {

    private let pushPlan: any PushPlanEligibilityProviding
    private let tipJar: any TipJarEligibilityProviding

    init(pushPlan: any PushPlanEligibilityProviding, tipJar: any TipJarEligibilityProviding) {
        self.pushPlan = pushPlan
        self.tipJar = tipJar
    }

    func isEligible(_ kind: SupportSheetKind) async -> Bool {
        switch kind {
        case .openSource, .gitHubStar, .appStoreRating: return true
        case .pushPlan: return await pushPlan.isPushPlanEligible()
        case .tipJar: return tipJar.isTipJarEligible
        }
    }
}

/// The live `pushPlan` rule.
@MainActor
final class LivePushPlanEligibility: PushPlanEligibilityProviding {

    private let isSupportedOS: Bool
    private let gate: any PushFeatureGating
    private let promptStore: PushUpdatePromptStoring

    init(
        isSupportedOS: Bool = PushOnboardingAvailability.isSupportedOS,
        gate: any PushFeatureGating,
        promptStore: PushUpdatePromptStoring = PushUpdatePromptPreferences()
    ) {
        self.isSupportedOS = isSupportedOS
        self.gate = gate
        self.promptStore = promptStore
    }

    func isPushPlanEligible() async -> Bool {
        guard isSupportedOS, promptStore.hasShown else { return false }
        return await !gate.hasSubscription()
    }
}

/// The live `tipJar` rule: like the Home tip card, an unknown subscription
/// state (first read pending) counts as a subscriber.
@MainActor
final class LiveTipJarEligibility: TipJarEligibilityProviding {

    private let tipJar: TipJarPromptService
    private let supporterStatus: any SupporterStatusProviding

    init(tipJar: TipJarPromptService, supporterStatus: any SupporterStatusProviding) {
        self.tipJar = tipJar
        self.supporterStatus = supporterStatus
    }

    var isTipJarEligible: Bool {
        !tipJar.hasTipped && supporterStatus.supporterState == .notSupporter
    }
}
