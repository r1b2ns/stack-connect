import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol PushOnboardingViewModelProtocol: ObservableObject {
    var uiState: PushOnboardingUiState { get set }

    /// Reads the plans and any active subscription, and sends the first
    /// `screen_view`. Once.
    func start() async
    func primary() async
    func secondary() async
    func back()
    /// Close at the top (not the onboarding): leaves at any page.
    func close()

    // Paywall
    func selectPlan(_ plan: PushSubscriptionPlan)
    func redeemCode() async
    func restorePurchases() async
}

// MARK: - UiState

/// How the subscription was obtained: the permission step's eyebrow.
enum PushSubscriptionArrival: Equatable, Sendable {
    /// Bought on the paywall (a trial or paid).
    case purchased
    /// An offer code redeemed on the paywall (its free months, if known).
    case redeemed(months: Int?)
    /// Active before the paywall (a code redeemed earlier, a restore).
    case alreadySubscribed

    var eyebrow: String {
        switch self {
        case .purchased:            return PushOnboardingCopy.subscribedEyebrow
        case .redeemed(let months): return PushOnboardingCopy.codeRedeemedEyebrow(months: months)
        case .alreadySubscribed:    return PushOnboardingCopy.alreadySubscribed
        }
    }

    /// `source` of the permission step's `screen_view`.
    var analyticsValue: String {
        switch self {
        case .purchased:         return "purchase"
        case .redeemed:          return "offer_code"
        case .alreadySubscribed: return "subscribed"
        }
    }
}

/// A plan card of the paywall.
struct PushPlanOption: Equatable, Identifiable {
    let plan: PushSubscriptionPlan
    let name: String
    let detail: String
    let price: String
    /// "Save 16%" on the yearly plan.
    let badge: String?
    var id: PushSubscriptionPlan { plan }
}

/// A row of "Already subscribed": `Plan  Yearly`.
struct PushOwnedRow: Equatable, Identifiable {
    let title: String
    let value: String
    var id: String { title }
}

struct PushOnboardingUiState: Equatable {
    var step: PushOnboardingStep = .live
    let context: PushOnboardingContext

    // Paywall
    /// The plans on sale (the catalog's until the App Store answers).
    var products: [PushSubscriptionProduct] = PushSubscriptionCatalog.fallbackProducts
    var selectedPlan: PushSubscriptionPlan = .yearly
    /// The subscription already active when the paywall opened (a code
    /// redeemed earlier): "Already subscribed" replaces the offer.
    var existingEntitlement: PushEntitlement?
    /// A purchase, restore or code sheet is running.
    var isPurchasing = false
    /// Why the last purchase, restore or code didn't go through.
    var paywallMessage: String?
    /// How the subscription was obtained, once it was.
    var arrival: PushSubscriptionArrival?

    // Permission
    /// The system prompt is showing.
    var isRequestingPermission = false
    /// Notifications were not allowed: the banner shows, the button says
    /// Continue ("Choose what sends alerts" then shows Settings › Push's
    /// notifications-off notice).
    var isPermissionDenied = false

    /// Set once the push pages ended: the onboarding moves on.
    var result: PushOnboardingResult?

    init(context: PushOnboardingContext, step: PushOnboardingStep = .live) {
        self.context = context
        self.step = step
    }

    // MARK: Derived: intro

    var canGoBack: Bool { step.previous != nil && result == nil && !isBusy }

    /// Close shows at the top of every page outside the onboarding.
    var showsClose: Bool { context.origin.canClose }

    /// Close leaves now (never while a purchase or the prompt runs).
    var canClose: Bool { showsClose && result == nil && !isBusy }

    /// What Close ends with: subscribed once the subscription was obtained
    /// (or already active), declined before.
    var closeResult: PushOnboardingResult { arrival != nil || isOwned ? .subscribed : .declined }

    var isBusy: Bool { isPurchasing || isRequestingPermission }

    /// The first page's example, picked by the profile (and, for Other, by
    /// the accounts connected).
    var intro: PushIntroExample { PushOnboardingCatalog.intro(for: context) }

    /// Page 2's alerts, in the profile's order.
    var alerts: [PushAlertExample] { PushOnboardingCatalog.alerts(for: context.profile) }

    // MARK: Derived: paywall

    /// "Already subscribed" in place of the offer.
    var isOwned: Bool { existingEntitlement != nil }

    func product(_ plan: PushSubscriptionPlan) -> PushSubscriptionProduct {
        products.first { $0.plan == plan } ?? PushSubscriptionCatalog.fallback(plan)
    }

    var selectedProduct: PushSubscriptionProduct { product(selectedPlan) }

    /// The trial this Apple ID can still get (the selected plan's).
    var trialDays: Int? { selectedProduct.hasFreeTrial ? selectedProduct.trialDays : nil }

    var isTrialOffered: Bool { trialDays != nil }

    /// Yearly first (selected by default), then Monthly.
    var planOptions: [PushPlanOption] {
        [PushSubscriptionPlan.yearly, .monthly].map { plan in
            let product = product(plan)
            let days = product.hasFreeTrial ? product.trialDays : nil
            return PushPlanOption(plan: plan, name: PushOnboardingCopy.planName(plan),
                                  detail: PushOnboardingCopy.planDetail(product, trialDays: days),
                                  price: product.displayPrice,
                                  badge: plan == .yearly ? yearlySavings.map(PushOnboardingCopy.saveBadge) : nil)
        }
    }

    /// What Yearly saves over twelve months of Monthly ("16%"); `nil` when
    /// it saves nothing.
    var yearlySavings: String? {
        let yearly = product(.yearly).price
        let monthly = product(.monthly).price
        guard monthly > 0 else { return nil }
        let ratio = 1 - (yearly as NSDecimalNumber).doubleValue / ((monthly * 12) as NSDecimalNumber).doubleValue
        guard ratio >= 0.01 else { return nil }
        return ratio.formatted(.percent.precision(.fractionLength(0)))
    }

    var renewalText: String { PushOnboardingCopy.renewal(selectedProduct, trialDays: trialDays) }

    /// The rows of "Already subscribed".
    var ownedRows: [PushOwnedRow] {
        guard let entitlement = existingEntitlement else { return [] }
        let product = product(entitlement.plan)
        var rows = [PushOwnedRow(title: PushOnboardingCopy.planRow, value: PushOnboardingCopy.planName(entitlement.plan))]
        if entitlement.source != .purchase {
            if let freeUntil = entitlement.freeUntil {
                rows.append(PushOwnedRow(title: PushOnboardingCopy.freeUntilRow, value: freeUntil.formatted(date: .abbreviated, time: .omitted)))
            }
            rows.append(PushOwnedRow(title: PushOnboardingCopy.thenRow, value: PushOnboardingCopy.priceSlashPeriod(product)))
        } else {
            if let renewsAt = entitlement.renewsAt {
                rows.append(PushOwnedRow(title: PushOnboardingCopy.renewsOnRow, value: renewsAt.formatted(date: .abbreviated, time: .omitted)))
            }
            rows.append(PushOwnedRow(title: PushOnboardingCopy.priceRow, value: PushOnboardingCopy.priceSlashPeriod(product)))
        }
        return rows
    }

    var ownedBody: String? {
        existingEntitlement.map { PushOnboardingCopy.ownedBody($0, product: product($0.plan)) }
    }

    // MARK: Derived: buttons

    var primaryTitle: String {
        switch step {
        case .live, .alerts: return PushOnboardingCopy.continueTitle
        case .privacy:       return PushOnboardingCopy.seePlans
        case .paywall:
            if isOwned { return PushOnboardingCopy.continueTitle }
            return trialDays.map(PushOnboardingCopy.startTrial(days:)) ?? PushOnboardingCopy.subscribe
        case .permission:
            return isPermissionDenied ? PushOnboardingCopy.continueTitle : PushOnboardingCopy.allowNotifications
        case .configure:
            return PushOnboardingCopy.done
        }
    }

    /// The paywall's offer is purple; everything else the accent color.
    var isPrimaryPurple: Bool { step == .paywall && !isOwned }

    var isPrimaryEnabled: Bool { result == nil && !isBusy }

    var isPrimaryBusy: Bool { (step == .paywall && isPurchasing) || (step == .permission && isRequestingPermission) }

    var secondaryTitle: String? {
        switch step {
        case .paywall where !isOwned: return PushOnboardingCopy.notNow
        default:                      return nil
        }
    }

    var isSecondaryEnabled: Bool { result == nil && !isBusy }

    /// Redeem Code, Restore Purchases, Terms and Privacy under the offer.
    var showsPaywallLinks: Bool { step == .paywall && !isOwned }
}

// MARK: - Implementation

/// The push pages' step engine. Every way out ends in `result`, which the
/// onboarding reads to go on to the app lock.
@MainActor
final class PushOnboardingViewModel: PushOnboardingViewModelProtocol {

    @Published var uiState: PushOnboardingUiState

    private let purchasing: any PushSubscriptionPurchasing
    private let entitlementReporter: any PushEntitlementReporting
    private let permission: any PushNotificationPermissionRequesting
    private let analytics: AnalyticsTracking
    private let subscriptions: (any SupporterStatusRefreshing)?
    private var hasStarted = false

    init(context: PushOnboardingContext,
         startStep: PushOnboardingStep = .first,
         dependencies: PushOnboardingDependencies) {
        self.uiState = PushOnboardingUiState(context: context, step: startStep)
        self.purchasing = dependencies.purchasing
        self.entitlementReporter = dependencies.entitlementReporter
        self.permission = dependencies.permission
        self.analytics = dependencies.analytics
        self.subscriptions = dependencies.subscriptions
    }

    // MARK: Start

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        trackScreen(uiState.step)
        Log.print.info("[PushOnboarding] Started (\(self.uiState.context.profile.rawValue, privacy: .public))")
        async let entitlement = purchasing.currentEntitlement()
        async let products = loadProducts()
        let (existing, loaded) = await (entitlement, products)
        uiState.existingEntitlement = existing
        if let loaded, !loaded.isEmpty { uiState.products = loaded }
        // Started past the paywall (the fake data mode's start step).
        if uiState.arrival == nil, ![.live, .alerts, .privacy, .paywall].contains(uiState.step) {
            uiState.arrival = existing != nil ? .alreadySubscribed : .purchased
        }
    }

    private func loadProducts() async -> [PushSubscriptionProduct]? {
        do {
            return try await purchasing.products()
        } catch {
            Log.print.error("[PushOnboarding] Plans not loaded, the catalog's prices show: \(error.localizedDescription, privacy: .public)")
            return nil
        }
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
        case .paywall:
            if uiState.isOwned {
                tap(.onboardingContinue, [AnalyticsParameterKey.subscribed: .bool(true)])
                await subscribed(.alreadySubscribed)
            } else {
                await purchase()
            }
        case .permission:
            await requestPermission()
        case .configure:
            // Each screen turned its alerts on already: nothing to apply.
            tap(.done)
            end(.subscribed)
        }
    }

    func secondary() async {
        guard uiState.isSecondaryEnabled else { return }
        switch uiState.step {
        case .paywall where !uiState.isOwned:
            tap(.onboardingPushNotNow)
            end(.declined)
        default:
            break
        }
    }

    func back() {
        guard uiState.canGoBack, let previous = uiState.step.previous else { return }
        tap(.onboardingBack)
        uiState.paywallMessage = nil
        go(previous)
    }

    func close() {
        guard uiState.canClose else { return }
        tap(.close)
        end(uiState.closeResult)
    }

    // MARK: Paywall

    func selectPlan(_ plan: PushSubscriptionPlan) {
        guard uiState.step == .paywall, !uiState.isBusy, uiState.selectedPlan != plan else { return }
        tap(.onboardingPushPlan, [AnalyticsParameterKey.kind: .string(plan.rawValue)])
        uiState.selectedPlan = plan
        uiState.paywallMessage = nil
    }

    private func purchase() async {
        let plan = uiState.selectedPlan
        tap(.onboardingPushSubscribe, [AnalyticsParameterKey.kind: .string(plan.rawValue),
                                       AnalyticsParameterKey.trial: .bool(uiState.isTrialOffered)])
        uiState.paywallMessage = nil
        uiState.isPurchasing = true
        let outcome = await purchasing.purchase(plan)
        uiState.isPurchasing = false
        guard uiState.result == nil else { return }
        let kind: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(plan.rawValue)]
        switch outcome {
        case .purchased(let entitlement):
            trackPurchase(.success, kind)
            await entitlementReporter.report(entitlement)
            await subscribed(.purchased)
        case .cancelled:
            trackPurchase(.cancelled, kind)
        case .pending:
            trackPurchase(.pending, kind)
            uiState.paywallMessage = PushOnboardingCopy.purchasePending
        case .failed(let failure):
            trackPurchase(.failure, kind)
            uiState.paywallMessage = failure == .notAllowed ? PushOnboardingCopy.purchaseNotAllowed : PushOnboardingCopy.purchaseFailed
        }
    }

    func redeemCode() async {
        guard uiState.step == .paywall, !uiState.isBusy, uiState.result == nil else { return }
        tap(.onboardingPushRedeem)
        uiState.paywallMessage = nil
        uiState.isPurchasing = true
        let outcome = await purchasing.redeemOfferCode()
        uiState.isPurchasing = false
        guard uiState.result == nil else { return }
        // Never the code: the app doesn't see it.
        let kind: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string("offer_code")]
        switch outcome {
        case .redeemed(let entitlement):
            trackPurchase(.success, kind)
            await entitlementReporter.report(entitlement)
            await subscribed(.redeemed(months: entitlement.freeMonths))
        case .cancelled:
            trackPurchase(.cancelled, kind)
        case .failed:
            trackPurchase(.failure, kind)
            uiState.paywallMessage = PushOnboardingCopy.redeemFailed
        }
    }

    func restorePurchases() async {
        guard uiState.step == .paywall, !uiState.isBusy, uiState.result == nil else { return }
        tap(.onboardingPushRestore)
        uiState.paywallMessage = nil
        uiState.isPurchasing = true
        let outcome = await purchasing.restore()
        uiState.isPurchasing = false
        guard uiState.result == nil else { return }
        let kind: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string("restore")]
        switch outcome {
        case .restored(let entitlement):
            trackPurchase(.success, kind)
            await entitlementReporter.report(entitlement)
            await subscribed(.alreadySubscribed)
        case .nothingToRestore:
            trackPurchase(.cancelled, kind)
            uiState.paywallMessage = PushOnboardingCopy.nothingToRestore
        case .failed:
            trackPurchase(.failure, kind)
            uiState.paywallMessage = PushOnboardingCopy.restoreFailed
        }
    }

    /// Subscribed one way or another: on to the notification permission.
    private func subscribed(_ arrival: PushSubscriptionArrival) async {
        uiState.arrival = arrival
        uiState.paywallMessage = nil
        go(.permission)
        // A subscriber gets no more tip prompts (`TipJarPromptService`).
        await subscriptions?.refreshSupporterState()
    }

    private func trackPurchase(_ result: AnalyticsResult, _ parameters: [String: AnalyticsValue]) {
        analytics.track(.action(.onboardingPushPurchase, on: .onboardingPushPaywall, result: result, parameters: parameters))
    }

    // MARK: Permission

    /// Allow Notifications shows the iOS prompt; after a refusal the banner
    /// shows and Continue goes on, alerts waiting for notifications.
    private func requestPermission() async {
        if uiState.isPermissionDenied {
            tap(.onboardingContinue, [AnalyticsParameterKey.enabled: .bool(false)])
            go(.configure)
            return
        }
        tap(.onboardingPushAllow)
        uiState.isRequestingPermission = true
        let allowed = await permission.requestAuthorization()
        uiState.isRequestingPermission = false
        guard uiState.result == nil else { return }
        analytics.track(.action(.onboardingPushPermission, on: .onboardingPushPermission,
                                parameters: [AnalyticsParameterKey.outcome: .string(allowed ? "allowed" : "denied")]))
        if allowed {
            go(.configure)
        } else {
            uiState.isPermissionDenied = true
        }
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
        switch step {
        case .live, .alerts, .privacy:
            parameters[AnalyticsParameterKey.page] = .int(step.introPage ?? 0)
            parameters[AnalyticsParameterKey.profile] = .string(uiState.context.profile.rawValue)
        case .paywall:
            parameters[AnalyticsParameterKey.trial] = .bool(uiState.isTrialOffered)
            parameters[AnalyticsParameterKey.subscribed] = .bool(uiState.isOwned)
            if uiState.context.origin != .onboarding {
                parameters[AnalyticsParameterKey.source] = .string(uiState.context.origin.rawValue)
            }
        case .permission:
            if let arrival = uiState.arrival { parameters[AnalyticsParameterKey.source] = .string(arrival.analyticsValue) }
        case .configure:
            break
        }
        analytics.track(.screenView(step.analyticsScreen, parameters: parameters))
    }

    private func tap(_ button: AnalyticsButton, _ parameters: [String: AnalyticsValue] = [:]) {
        guard uiState.result == nil else { return }
        analytics.track(.buttonTap(button, on: uiState.step.analyticsScreen, parameters: parameters))
    }
}
