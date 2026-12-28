import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol OfferCodeDetailViewModelProtocol: ObservableObject {
    var uiState: OfferCodeDetailUiState { get set }
    func load() async
    func refresh() async

    /// "New Custom Code": opens its form with fresh values.
    func presentCustomCodeForm()
    func createCustomCode() async -> Bool

    /// "Generate One-Time Codes": opens its form with fresh values.
    func presentBatchForm()
    func createBatch() async -> Bool

    /// Asks before deactivating (irreversible).
    func requestDeactivation(_ target: OfferCodeDeactivation)
    func deactivate(_ target: OfferCodeDeactivation) async

    /// The text a custom code is shared with: the code and its redemption link.
    func shareText(for code: OfferCodeCustomCodeModel) -> String?

    /// Downloads the codes of a batch and puts them on the share sheet as CSV.
    func shareBatch(_ batch: OfferCodeBatchModel) async
    /// The share sheet closed: its temp file is deleted.
    func shareDidFinish()
}

// MARK: - Drafts

/// Apple accepts code expirations up to 6 months after the code is created
/// (custom codes and one-time-use batches alike).
enum OfferCodeExpirationLimit {
    static let months = 6

    /// The first day a code may expire: tomorrow.
    static func earliest(from now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
    }

    /// The last day a code may expire: 6 months from `now`.
    static func latest(from now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .month, value: months, to: now) ?? now
    }

    static func range(from now: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        earliest(from: now, calendar: calendar)...latest(from: now, calendar: calendar)
    }

    /// Whether `date` falls on a day Apple accepts (compared by calendar day).
    static func contains(_ date: Date, from now: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= calendar.startOfDay(for: earliest(from: now, calendar: calendar))
            && day <= calendar.startOfDay(for: latest(from: now, calendar: calendar))
    }
}

/// The new custom code form.
struct OfferCodeCustomCodeDraft: Equatable {
    /// App Store Connect's limit on a custom code.
    static let codeLimit = 64
    /// How many times a custom code can be redeemed. Apple accepted 500 and
    /// refused 10 (plan D8).
    static let redemptionRange = 500...25_000

    var code = ""
    /// How many times the code can be redeemed; `nil` while the field
    /// doesn't hold a number. Starts at the minimum, 500.
    var redemptionLimit: Int? = 500
    var hasExpiration = false
    var expirationDate: Date
    /// When the form opened: the 6-month expiration cap counts from it.
    let openedAt: Date

    init(now: Date) {
        openedAt = now
        expirationDate = Calendar.current.date(byAdding: .month, value: 1, to: now) ?? now
    }

    /// The expiration days the picker offers (tomorrow to 6 months).
    var expirationRange: ClosedRange<Date> { OfferCodeExpirationLimit.range(from: openedAt) }

    var isExpirationValid: Bool {
        !hasExpiration || OfferCodeExpirationLimit.contains(expirationDate, from: openedAt)
    }

    /// The code as App Store Connect stores it: upper case, no spaces.
    var normalizedCode: String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Letters and digits only, 1–64 characters.
    var isCodeValid: Bool {
        let value = normalizedCode
        guard !value.isEmpty, value.count <= Self.codeLimit else { return false }
        return value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
    }

    var isRedemptionLimitValid: Bool {
        redemptionLimit.map(Self.redemptionRange.contains) ?? false
    }

    var isValid: Bool { isCodeValid && isRedemptionLimitValid && isExpirationValid }
}

/// The new one-time-use batch form.
struct OfferCodeBatchDraft: Equatable {
    /// Apple's production limits on a batch (sandbox: 10–10,000), plan D8.
    static let productionRange = 500...25_000

    /// `nil` while the field doesn't hold a number.
    var numberOfCodes: Int? = 500
    var expirationDate: Date
    /// When the form opened: the 6-month expiration cap counts from it.
    let openedAt: Date

    init(now: Date) {
        openedAt = now
        expirationDate = Calendar.current.date(byAdding: .month, value: 1, to: now) ?? now
    }

    /// The expiration days the picker offers (tomorrow to 6 months).
    var expirationRange: ClosedRange<Date> { OfferCodeExpirationLimit.range(from: openedAt) }

    var isCountValid: Bool { numberOfCodes.map(Self.productionRange.contains) ?? false }

    var isValid: Bool { isCountValid && OfferCodeExpirationLimit.contains(expirationDate, from: openedAt) }
}

/// What a deactivation applies to.
enum OfferCodeDeactivation: Identifiable, Equatable {
    case offer(OfferCodeModel)
    case customCode(OfferCodeCustomCodeModel)
    case batch(OfferCodeBatchModel)

    var id: String {
        switch self {
        case .offer(let offer): return "offer-\(offer.id)"
        case .customCode(let code): return "custom-\(code.id)"
        case .batch(let batch): return "batch-\(batch.id)"
        }
    }

    var confirmation: StackConfirmation {
        let message: String
        switch self {
        case .offer:
            message = String(localized: "Every code of this offer stops working, and the offer can't be turned back on.", comment: "Offer codes: confirmation message before deactivating an offer.")
        case .customCode(let code):
            let value = code.code ?? ""
            message = String(localized: "\(value) can no longer be redeemed, and it can't be turned back on.", comment: "Offer codes: confirmation message before deactivating a custom code; the argument is the code.")
        case .batch:
            message = String(localized: "The codes of this batch can no longer be redeemed, and they can't be turned back on.", comment: "Offer codes: confirmation message before deactivating a batch of one-time-use codes.")
        }
        return StackConfirmation(
            title: title,
            message: message,
            confirmTitle: String(localized: "Deactivate", comment: "Offer codes: button that deactivates an offer, a custom code or a batch."),
            isDestructive: true,
            confirmIdentifier: "offerCodeDetail.confirmDeactivate"
        )
    }

    private var title: String {
        switch self {
        case .offer:
            return String(localized: "Deactivate Offer?", comment: "Offer codes: confirmation title before deactivating an offer.")
        case .customCode:
            return String(localized: "Deactivate Code?", comment: "Offer codes: confirmation title before deactivating a custom code.")
        case .batch:
            return String(localized: "Deactivate Codes?", comment: "Offer codes: confirmation title before deactivating a batch of one-time-use codes.")
        }
    }
}

// MARK: - UiState

struct OfferCodeDetailUiState {
    let appId: String
    let account: AccountModel
    let subscription: OfferCodeSubscriptionModel
    var offer: OfferCodeModel
    var customCodes: [OfferCodeCustomCodeModel] = []
    var batches: [OfferCodeBatchModel] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?

    // Custom code form
    var showCustomCodeForm = false
    var customCodeDraft: OfferCodeCustomCodeDraft
    var isCreatingCustomCode = false
    var customCodeError: String?

    // Batch form
    var showBatchForm = false
    var batchDraft: OfferCodeBatchDraft
    var isCreatingBatch = false
    var batchError: String?

    // Deactivation
    var pendingDeactivation: OfferCodeDeactivation?
    var isDeactivating = false
    var actionError: String?

    // Share
    var preparingShareBatchId: String?
    var shareItem: OfferCodeBatchShareItem?
    var shareError: String?

    var toastMessage: ToastMessage?

    init(appId: String, account: AccountModel, subscription: OfferCodeSubscriptionModel, offer: OfferCodeModel, now: Date) {
        self.appId = appId
        self.account = account
        self.subscription = subscription
        self.offer = offer
        self.customCodeDraft = OfferCodeCustomCodeDraft(now: now)
        self.batchDraft = OfferCodeBatchDraft(now: now)
    }

    /// Creating and deactivating need edit access to the account's apps.
    var canManage: Bool { account.canEdit(.apps) }

    /// New codes only on an active offer.
    var canAddCodes: Bool { canManage && offer.isActive }
}

// MARK: - Implementation

/// One subscription offer (plan `offer-codes.md`): custom codes (one code
/// many people can redeem, D8), then one-time-use batches (one code per
/// friend); create, share and
/// deactivate (D4, irreversible, always confirmed).
@MainActor
final class OfferCodeDetailViewModel: OfferCodeDetailViewModelProtocol {

    typealias ConnectionFactory = (AppleCredentials) -> any AppleOfferCodesConnecting

    @Published var uiState: OfferCodeDetailUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let connectionFactory: ConnectionFactory
    private let exporter: OfferCodeBatchExporter
    private let notificationCenter: NotificationCenter
    private let now: () -> Date
    private var loadGeneration = 0
    private var connection: (any AppleOfferCodesConnecting)?

    init(
        offer: OfferCodeModel,
        subscription: OfferCodeSubscriptionModel,
        appId: String,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        connectionFactory: @escaping ConnectionFactory = { AppleAccountConnection(credentials: $0) },
        exporter: OfferCodeBatchExporter = OfferCodeBatchExporter(),
        notificationCenter: NotificationCenter = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = OfferCodeDetailUiState(appId: appId, account: account, subscription: subscription, offer: offer, now: now())
        self.keychain = keychain
        self.analytics = analytics
        self.connectionFactory = connectionFactory
        self.exporter = exporter
        self.notificationCenter = notificationCenter
        self.now = now
    }

    // MARK: Load

    func load() async {
        _ = await performLoad()
    }

    func refresh() async {
        let succeeded = await performLoad()
        analytics.track(.action(.refresh, on: .offerCodeDetail, result: succeeded ? .success : .failure))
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
            let offerId = uiState.offer.id
            async let customCodes = connection.fetchCustomCodes(offerCodeId: offerId)
            async let batches = connection.fetchOneTimeUseBatches(offerCodeId: offerId)
            let (codes, loadedBatches) = try await (customCodes, batches)
            guard generation == loadGeneration else { return true }
            uiState.customCodes = Self.sorted(codes)
            uiState.batches = Self.sorted(loadedBatches)
            Log.print.info("[OfferCodeDetail] Loaded \(codes.count) custom codes, \(loadedBatches.count) batches")
            await reloadOffer()
            return true
        } catch {
            guard generation == loadGeneration else { return false }
            uiState.error = OfferCodeErrorMessage.message(for: error)
            Log.print.error("[OfferCodeDetail] Load failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Active first, newest first.
    static func sorted(_ codes: [OfferCodeCustomCodeModel]) -> [OfferCodeCustomCodeModel] {
        codes.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return (lhs.createdDate ?? .distantPast) > (rhs.createdDate ?? .distantPast)
        }
    }

    /// Active first, newest first.
    static func sorted(_ batches: [OfferCodeBatchModel]) -> [OfferCodeBatchModel] {
        batches.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return (lhs.createdDate ?? .distantPast) > (rhs.createdDate ?? .distantPast)
        }
    }

    // MARK: Offer

    /// Reads the offer again (its code count changes with every custom code
    /// and batch, as App Store Connect computes it) and tells the offer list.
    /// Best effort: a failed read keeps the offer as shown.
    private func reloadOffer() async {
        guard let connection = createConnection() else { return }
        let offerId = uiState.offer.id
        do {
            let offers = try await connection.fetchOfferCodes(subscriptionId: uiState.subscription.id)
            guard let fresh = offers.first(where: { $0.id == offerId }) else { return }
            guard fresh != uiState.offer else { return }
            uiState.offer = fresh
            notificationCenter.post(name: .offerCodeDidChange, object: fresh)
        } catch {
            Log.print.info("[OfferCodeDetail] Offer reload failed: \(error.localizedDescription)")
        }
    }

    // MARK: Custom codes

    func presentCustomCodeForm() {
        guard uiState.canAddCodes else { return }
        uiState.customCodeDraft = OfferCodeCustomCodeDraft(now: now())
        uiState.customCodeError = nil
        uiState.showCustomCodeForm = true
    }

    func createCustomCode() async -> Bool {
        let draft = uiState.customCodeDraft
        guard draft.isValid, let redemptionLimit = draft.redemptionLimit, !uiState.isCreatingCustomCode else { return false }
        let screen = AnalyticsScreen.offerCodeCustomCodeCreate
        let parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.count: .int(redemptionLimit),
            AnalyticsParameterKey.enabled: .bool(draft.hasExpiration)
        ]
        analytics.track(.buttonTap(.create, on: screen))
        uiState.isCreatingCustomCode = true
        uiState.customCodeError = nil
        defer { uiState.isCreatingCustomCode = false }

        guard let connection = createConnection() else {
            uiState.customCodeError = String(localized: "No credentials found for this account")
            analytics.track(.action(.createCustomOfferCode, on: screen, result: .failure, parameters: parameters))
            return false
        }

        do {
            let code = try await connection.createCustomCode(
                offerCodeId: uiState.offer.id,
                code: draft.normalizedCode,
                numberOfCodes: redemptionLimit,
                expirationDate: draft.hasExpiration ? OfferCodeDate.apiDay(draft.expirationDate) : nil
            )
            uiState.customCodes = Self.sorted([code] + uiState.customCodes.filter { $0.id != code.id })
            uiState.showCustomCodeForm = false
            await reloadOffer()
            uiState.toastMessage = ToastMessage(
                String(localized: "Code created", comment: "Offer codes: toast after a custom code was created."),
                icon: "checkmark.circle"
            )
            analytics.track(.action(.createCustomOfferCode, on: screen, result: .success, parameters: parameters))
            return true
        } catch {
            uiState.customCodeError = OfferCodeErrorMessage.message(for: error)
            analytics.track(.action(.createCustomOfferCode, on: screen, result: .failure, parameters: parameters))
            Log.print.error("[OfferCodeDetail] Custom code create failed: \(error.localizedDescription)")
            return false
        }
    }

    func shareText(for code: OfferCodeCustomCodeModel) -> String? {
        guard let value = code.code, !value.isEmpty, let connection = createConnection() else { return nil }
        let url = connection.redemptionURL(appId: uiState.appId, code: value)
        return String(
            localized: "Here's a code for \(uiState.subscription.displayName): \(value)\nRedeem it on the App Store: \(url)",
            comment: "Offer codes: the text a custom code is shared with. Arguments: subscription name, the code, the App Store redemption link."
        )
    }

    // MARK: Batches

    func presentBatchForm() {
        guard uiState.canAddCodes else { return }
        uiState.batchDraft = OfferCodeBatchDraft(now: now())
        uiState.batchError = nil
        uiState.showBatchForm = true
    }

    func createBatch() async -> Bool {
        let draft = uiState.batchDraft
        guard draft.isValid, let numberOfCodes = draft.numberOfCodes, !uiState.isCreatingBatch else { return false }
        let screen = AnalyticsScreen.offerCodeBatchCreate
        let parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.count: .int(numberOfCodes)]
        analytics.track(.buttonTap(.create, on: screen))
        uiState.isCreatingBatch = true
        uiState.batchError = nil
        defer { uiState.isCreatingBatch = false }

        guard let connection = createConnection() else {
            uiState.batchError = String(localized: "No credentials found for this account")
            analytics.track(.action(.createOfferCodeBatch, on: screen, result: .failure, parameters: parameters))
            return false
        }

        do {
            let batch = try await connection.createOneTimeUseBatch(
                offerCodeId: uiState.offer.id,
                numberOfCodes: numberOfCodes,
                expirationDate: OfferCodeDate.apiDay(draft.expirationDate)
            )
            uiState.batches = Self.sorted([batch] + uiState.batches.filter { $0.id != batch.id })
            uiState.showBatchForm = false
            await reloadOffer()
            uiState.toastMessage = ToastMessage(
                String(localized: "Codes requested. App Store Connect may take a few minutes to generate them.", comment: "Offer codes: toast after a batch of one-time-use codes was requested."),
                icon: "clock"
            )
            analytics.track(.action(.createOfferCodeBatch, on: screen, result: .success, parameters: parameters))
            return true
        } catch {
            uiState.batchError = OfferCodeErrorMessage.message(for: error)
            analytics.track(.action(.createOfferCodeBatch, on: screen, result: .failure, parameters: parameters))
            Log.print.error("[OfferCodeDetail] Batch create failed: \(error.localizedDescription)")
            return false
        }
    }

    func shareBatch(_ batch: OfferCodeBatchModel) async {
        guard uiState.preparingShareBatchId == nil else { return }
        let screen = AnalyticsScreen.offerCodeDetail
        analytics.track(.buttonTap(.shareBatchCodes, on: screen))
        uiState.shareError = nil

        guard let connection = createConnection() else {
            uiState.shareError = String(localized: "No credentials found for this account")
            analytics.track(.action(.shareOfferCodeBatch, on: screen, result: .failure))
            return
        }

        uiState.preparingShareBatchId = batch.id
        defer { uiState.preparingShareBatchId = nil }

        do {
            let values = try await connection.fetchOneTimeUseCodeValues(batchId: batch.id)
            guard !values.isEmpty else {
                uiState.shareError = String(localized: "App Store Connect is still generating these codes. Try again in a few minutes.", comment: "Offer codes: sharing a batch whose codes are not ready yet.")
                analytics.track(.action(.shareOfferCodeBatch, on: screen, result: .failure))
                return
            }
            let item = try exporter.export(values: values, offerName: uiState.offer.displayName, batchId: batch.id)
            shareDidFinish()
            uiState.shareItem = item
            analytics.track(.action(.shareOfferCodeBatch, on: screen, result: .success, parameters: [AnalyticsParameterKey.count: .int(item.count)]))
            Log.print.info("[OfferCodeDetail] Prepared \(item.count) codes of batch \(batch.id) to share")
        } catch {
            uiState.shareError = OfferCodeErrorMessage.message(for: error)
            analytics.track(.action(.shareOfferCodeBatch, on: screen, result: .failure))
            Log.print.error("[OfferCodeDetail] Batch share failed: \(error.localizedDescription)")
        }
    }

    func shareDidFinish() {
        uiState.shareItem?.cleanUp()
        uiState.shareItem = nil
    }

    // MARK: Deactivate

    func requestDeactivation(_ target: OfferCodeDeactivation) {
        guard uiState.canManage else { return }
        uiState.actionError = nil
        uiState.pendingDeactivation = target
    }

    func deactivate(_ target: OfferCodeDeactivation) async {
        let screen = AnalyticsScreen.offerCodeDetail
        analytics.track(.buttonTap(.confirmDeactivate, on: screen))
        uiState.pendingDeactivation = nil
        uiState.isDeactivating = true
        uiState.actionError = nil
        defer { uiState.isDeactivating = false }

        let action: AnalyticsAction
        switch target {
        case .offer: action = .deactivateOfferCode
        case .customCode: action = .deactivateCustomOfferCode
        case .batch: action = .deactivateOfferCodeBatch
        }

        guard let connection = createConnection() else {
            uiState.actionError = String(localized: "No credentials found for this account")
            analytics.track(.action(action, on: screen, result: .failure))
            return
        }

        do {
            switch target {
            case .offer(let offer):
                var updated = try await connection.deactivateOfferCode(offerCodeId: offer.id)
                updated.isActive = false
                uiState.offer = updated
                uiState.customCodes = uiState.customCodes.map { var code = $0; code.isActive = false; return code }
                uiState.batches = uiState.batches.map { var batch = $0; batch.isActive = false; return batch }
                notificationCenter.post(name: .offerCodeDidChange, object: updated)
            case .customCode(let code):
                var updated = try await connection.deactivateCustomCode(customCodeId: code.id)
                updated.isActive = false
                uiState.customCodes = Self.sorted(uiState.customCodes.map { $0.id == updated.id ? updated : $0 })
            case .batch(let batch):
                var updated = try await connection.deactivateOneTimeUseBatch(batchId: batch.id)
                updated.isActive = false
                uiState.batches = Self.sorted(uiState.batches.map { $0.id == updated.id ? updated : $0 })
            }
            uiState.toastMessage = ToastMessage(
                String(localized: "Deactivated", comment: "Offer codes: toast after an offer, a custom code or a batch was deactivated."),
                icon: "nosign"
            )
            analytics.track(.action(action, on: screen, result: .success))
        } catch {
            uiState.actionError = OfferCodeErrorMessage.message(for: error)
            analytics.track(.action(action, on: screen, result: .failure))
            Log.print.error("[OfferCodeDetail] Deactivate failed: \(error.localizedDescription)")
        }
    }

    /// The account's connection, built once per screen (share texts are
    /// computed on every redraw).
    private func createConnection() -> (any AppleOfferCodesConnecting)? {
        if let connection { return connection }
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            return nil
        }
        let made = connectionFactory(credentials)
        connection = made
        return made
    }
}
