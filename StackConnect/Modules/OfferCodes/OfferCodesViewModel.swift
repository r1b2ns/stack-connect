import Foundation
import StackProtocols

// MARK: - Notifications

extension Notification.Name {
    /// Posted by the offer detail after the offer changed (deactivated);
    /// `object` is the updated `OfferCodeModel`.
    static let offerCodeDidChange = Notification.Name("StackConnect.offerCodeDidChange")
}

// MARK: - Protocol

@MainActor
protocol OfferCodesViewModelProtocol: ObservableObject {
    var uiState: OfferCodesUiState { get set }
    func load() async
    func refresh() async
    /// "New Offer": opens the form (only with at least one subscription).
    func presentCreate()
    /// A new offer was created on `subscriptionId` (from the form).
    func didCreate(_ offer: OfferCodeModel, subscriptionId: String)
    /// An offer changed elsewhere (its detail deactivated it).
    func replace(_ offer: OfferCodeModel)
}

// MARK: - UiState

/// One subscription and its offers, under its group.
struct OfferCodesSubscriptionSection: Identifiable, Equatable {
    let group: OfferCodeSubscriptionGroupModel
    let subscription: OfferCodeSubscriptionModel
    var offers: [OfferCodeModel]

    var id: String { subscription.id }
}

struct OfferCodesUiState {
    let app: AppModel
    let account: AccountModel
    var groups: [OfferCodeSubscriptionGroupModel] = []
    /// Offers per subscription id, active ones first.
    var offersBySubscription: [String: [OfferCodeModel]] = [:]
    var isLoading = false
    var hasLoaded = false
    var error: String?
    var showCreate = false
    var toastMessage: ToastMessage?

    /// Every subscription of every group, in App Store Connect's order.
    var subscriptions: [OfferCodeSubscriptionModel] {
        groups.flatMap(\.subscriptions)
    }

    var sections: [OfferCodesSubscriptionSection] {
        groups.flatMap { group in
            group.subscriptions.map { subscription in
                OfferCodesSubscriptionSection(
                    group: group,
                    subscription: subscription,
                    offers: offersBySubscription[subscription.id] ?? []
                )
            }
        }
    }

    /// Creating and deactivating need edit access to the account's apps.
    var canManage: Bool { account.canEdit(.apps) }

    var canCreate: Bool { canManage && !subscriptions.isEmpty }
}

// MARK: - Implementation

/// The auto-renewable subscriptions of an app, grouped, with the offer codes
/// of each (plan `offer-codes.md`). Loaded from the API on every appearance
/// (lists are small; no cache, D6), pull to refresh, "New Offer".
@MainActor
final class OfferCodesViewModel: OfferCodesViewModelProtocol {

    typealias ConnectionFactory = (AppleCredentials) -> any AppleOfferCodesConnecting

    @Published var uiState: OfferCodesUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let connectionFactory: ConnectionFactory
    private var loadGeneration = 0

    init(
        app: AppModel,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        connectionFactory: @escaping ConnectionFactory = { AppleAccountConnection(credentials: $0) }
    ) {
        self.uiState = OfferCodesUiState(app: app, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.connectionFactory = connectionFactory
    }

    func load() async {
        _ = await performLoad()
    }

    func refresh() async {
        let succeeded = await performLoad()
        analytics.track(.action(.refresh, on: .offerCodes, result: succeeded ? .success : .failure))
    }

    private func performLoad() async -> Bool {
        loadGeneration += 1
        let generation = loadGeneration
        uiState.isLoading = true
        uiState.error = nil
        defer {
            if generation == loadGeneration {
                uiState.isLoading = false
                uiState.hasLoaded = true
            }
        }

        guard let connection = createConnection() else {
            uiState.error = String(localized: "No credentials found for this account")
            return false
        }

        do {
            let groups = try await connection.fetchSubscriptionGroups(appId: uiState.app.id)
            let subscriptionIds = groups.flatMap(\.subscriptions).map(\.id)
            let offers = try await Self.fetchOffers(subscriptionIds: subscriptionIds, connection: connection)
            guard generation == loadGeneration else { return true }
            uiState.groups = groups
            uiState.offersBySubscription = offers.mapValues(Self.sorted)
            Log.print.info("[OfferCodes] Loaded \(subscriptionIds.count) subscriptions, \(offers.values.map(\.count).reduce(0, +)) offers")
            return true
        } catch {
            guard generation == loadGeneration else { return false }
            uiState.error = OfferCodeErrorMessage.message(for: error)
            Log.print.error("[OfferCodes] Load failed: \(error.localizedDescription)")
            return false
        }
    }

    /// The offers of every subscription, fetched concurrently.
    private static func fetchOffers(
        subscriptionIds: [String],
        connection: any AppleOfferCodesConnecting
    ) async throws -> [String: [OfferCodeModel]] {
        try await withThrowingTaskGroup(of: (String, [OfferCodeModel]).self) { group in
            for id in subscriptionIds {
                group.addTask { (id, try await connection.fetchOfferCodes(subscriptionId: id)) }
            }
            var result: [String: [OfferCodeModel]] = [:]
            for try await (id, offers) in group {
                result[id] = offers
            }
            return result
        }
    }

    /// Active offers first, then by name.
    static func sorted(_ offers: [OfferCodeModel]) -> [OfferCodeModel] {
        offers.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    func presentCreate() {
        guard uiState.canCreate else { return }
        uiState.showCreate = true
    }

    func didCreate(_ offer: OfferCodeModel, subscriptionId: String) {
        uiState.showCreate = false
        var offers = uiState.offersBySubscription[subscriptionId] ?? []
        offers.removeAll { $0.id == offer.id }
        offers.append(offer)
        uiState.offersBySubscription[subscriptionId] = Self.sorted(offers)
        uiState.toastMessage = ToastMessage(
            String(localized: "Offer created", comment: "Offer codes: toast after a new offer was created."),
            icon: "checkmark.circle"
        )
    }

    func replace(_ offer: OfferCodeModel) {
        for (subscriptionId, offers) in uiState.offersBySubscription {
            guard let index = offers.firstIndex(where: { $0.id == offer.id }) else { continue }
            var updated = offers
            updated[index] = offer
            uiState.offersBySubscription[subscriptionId] = Self.sorted(updated)
            return
        }
    }

    private func createConnection() -> (any AppleOfferCodesConnecting)? {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            return nil
        }
        return connectionFactory(credentials)
    }
}
