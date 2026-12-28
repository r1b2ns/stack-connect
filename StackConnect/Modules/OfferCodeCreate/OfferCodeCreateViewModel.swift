import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol OfferCodeCreateViewModelProtocol: ObservableObject {
    var uiState: OfferCodeCreateUiState { get set }
    /// Turns an eligibility on or off.
    func toggle(_ eligibility: OfferCodeEligibility)
    /// Creates the free offer. Returns the created offer, or `nil` on failure
    /// (`uiState.error` says why).
    func create() async -> OfferCodeModel?
}

// MARK: - UiState

struct OfferCodeCreateUiState {
    /// App Store Connect's limit on an offer's reference name.
    static let nameLimit = 64

    let appId: String
    let account: AccountModel
    let subscriptions: [OfferCodeSubscriptionModel]
    var subscriptionId: String
    var name = ""
    var duration: OfferCodeFreeDuration = .oneMonth
    var eligibilities: Set<OfferCodeEligibility> = [.new]
    var stacking: OfferCodeStacking = .stackWithIntroOffers
    var isCreating = false
    var error: String?

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isNameTooLong: Bool { trimmedName.count > Self.nameLimit }

    var canCreate: Bool {
        !isCreating
            && !trimmedName.isEmpty
            && !isNameTooLong
            && !eligibilities.isEmpty
            && subscriptions.contains { $0.id == subscriptionId }
    }

    /// The selected eligibilities in App Store Connect's order.
    var orderedEligibilities: [OfferCodeEligibility] {
        OfferCodeEligibility.allCases.filter(eligibilities.contains)
    }
}

// MARK: - Implementation

/// The new offer form (free only in v1, plan D2): subscription, reference
/// name, duration, who can redeem it and how it combines with an
/// introductory offer. The free offer is created in every territory of the
/// subscription (D9).
@MainActor
final class OfferCodeCreateViewModel: OfferCodeCreateViewModelProtocol {

    typealias ConnectionFactory = (AppleCredentials) -> any AppleOfferCodesConnecting

    @Published var uiState: OfferCodeCreateUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let connectionFactory: ConnectionFactory

    init(
        appId: String,
        account: AccountModel,
        subscriptions: [OfferCodeSubscriptionModel],
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        connectionFactory: @escaping ConnectionFactory = { AppleAccountConnection(credentials: $0) }
    ) {
        self.uiState = OfferCodeCreateUiState(
            appId: appId,
            account: account,
            subscriptions: subscriptions,
            subscriptionId: subscriptions.first?.id ?? ""
        )
        self.keychain = keychain
        self.analytics = analytics
        self.connectionFactory = connectionFactory
    }

    func toggle(_ eligibility: OfferCodeEligibility) {
        if uiState.eligibilities.contains(eligibility) {
            uiState.eligibilities.remove(eligibility)
        } else {
            uiState.eligibilities.insert(eligibility)
        }
    }

    func create() async -> OfferCodeModel? {
        guard uiState.canCreate else { return nil }
        let parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.kind: .string(uiState.duration.rawValue),
            AnalyticsParameterKey.count: .int(uiState.eligibilities.count)
        ]
        analytics.track(.buttonTap(.create, on: .offerCodeCreate))
        uiState.isCreating = true
        uiState.error = nil
        defer { uiState.isCreating = false }

        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            uiState.error = String(localized: "No credentials found for this account")
            analytics.track(.action(.createOfferCode, on: .offerCodeCreate, result: .failure, parameters: parameters))
            return nil
        }
        let connection = connectionFactory(credentials)

        do {
            let offer = try await connection.createFreeOfferCode(
                subscriptionId: uiState.subscriptionId,
                name: uiState.trimmedName,
                eligibilities: uiState.orderedEligibilities,
                stacking: uiState.stacking,
                duration: uiState.duration
            )
            analytics.track(.action(.createOfferCode, on: .offerCodeCreate, result: .success, parameters: parameters))
            Log.print.info("[OfferCodeCreate] Created offer \(offer.id)")
            return offer
        } catch {
            uiState.error = OfferCodeErrorMessage.message(for: error)
            analytics.track(.action(.createOfferCode, on: .offerCodeCreate, result: .failure, parameters: parameters))
            Log.print.error("[OfferCodeCreate] Create failed: \(error.localizedDescription)")
            return nil
        }
    }
}
