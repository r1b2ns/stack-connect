import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// Offer Codes → an offer: custom codes, one-time-use batches, deactivation, share.
@MainActor
final class OfferCodeDetailViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleOfferCodesConnection!
    private var notificationCenter: NotificationCenter!
    private var directory: URL!
    private let account = AccountModel(name: "Team", providerType: .apple)
    private let now = Date(timeIntervalSince1970: 1_798_000_000) // Dec 2026

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        connection = MockAppleOfferCodesConnection()
        notificationCenter = NotificationCenter()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("OfferCodeDetailTests-\(UUID().uuidString)")
        keychain.setObject(
            AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key"),
            forKey: "credentials.\(account.id)"
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        keychain = nil
        analytics = nil
        connection = nil
        notificationCenter = nil
        try await super.tearDown()
    }

    private func makeSUT(offer: OfferCodeModel = .stub(id: "offer-1", name: "Friends"), account: AccountModel? = nil) -> OfferCodeDetailViewModel {
        let connection = connection!
        let now = now
        return OfferCodeDetailViewModel(
            offer: offer,
            subscription: .stub(id: "monthly"),
            appId: "app-1",
            account: account ?? self.account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection },
            exporter: OfferCodeBatchExporter(directory: directory),
            notificationCenter: notificationCenter,
            now: { now }
        )
    }

    private func code(_ id: String, active: Bool = true, daysAgo: Double = 0) -> OfferCodeCustomCodeModel {
        OfferCodeCustomCodeModel(id: id, code: id.uppercased(), numberOfCodes: 5,
                                 createdDate: now.addingTimeInterval(-daysAgo * 86_400), expirationDate: nil, isActive: active)
    }

    private func batch(_ id: String, active: Bool = true, daysAgo: Double = 0) -> OfferCodeBatchModel {
        OfferCodeBatchModel(id: id, numberOfCodes: 500, createdDate: now.addingTimeInterval(-daysAgo * 86_400),
                            expirationDate: nil, isActive: active, environment: .production)
    }

    // MARK: - Load

    func testLoadSortsActiveFirstThenNewest() async {
        connection.customCodes = [code("old", daysAgo: 5), code("off", active: false), code("new", daysAgo: 1)]
        connection.batches = [batch("b-off", active: false), batch("b-on")]
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.customCodes.map(\.id), ["new", "old", "off"])
        XCTAssertEqual(sut.uiState.batches.map(\.id), ["b-on", "b-off"])
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertNil(sut.uiState.error)
    }

    func testLoadFailureShowsTheError() async {
        connection.codesError = StackError.Http(status: 403, message: "FORBIDDEN")
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.error, OfferCodeErrorMessage.forbidden)
    }

    // MARK: - Custom codes

    func testCustomCodeDraftValidation() {
        var draft = OfferCodeCustomCodeDraft(now: now)
        XCTAssertFalse(draft.isValid)
        draft.code = " friends2027 "
        XCTAssertEqual(draft.normalizedCode, "FRIENDS2027")
        XCTAssertTrue(draft.isValid)
        draft.code = "FRIENDS-2027"
        XCTAssertFalse(draft.isCodeValid)
        draft.code = "ÇÃO"
        XCTAssertFalse(draft.isCodeValid)
        draft.code = String(repeating: "A", count: OfferCodeCustomCodeDraft.codeLimit + 1)
        XCTAssertFalse(draft.isCodeValid)
        draft.code = "OK"
        draft.redemptionLimit = 0
        XCTAssertFalse(draft.isValid)
    }

    /// Regression: typed limits are validated, never clamped. Apple accepts
    /// 500 to 25,000 (it refused 10).
    func testTypedRedemptionLimitIsValidatedNotClamped() async {
        let sut = makeSUT()
        sut.presentCustomCodeForm()
        sut.uiState.customCodeDraft.code = "FRIENDS"

        for invalid in [nil, 0, 10, 499, 25_001] as [Int?] {
            sut.uiState.customCodeDraft.redemptionLimit = invalid
            XCTAssertFalse(sut.uiState.customCodeDraft.isRedemptionLimitValid, "\(String(describing: invalid))")
            XCTAssertFalse(sut.uiState.customCodeDraft.isValid, "\(String(describing: invalid))")
            let created = await sut.createCustomCode()
            XCTAssertFalse(created)
            XCTAssertEqual(sut.uiState.customCodeDraft.redemptionLimit, invalid, "kept as typed")
        }
        XCTAssertTrue(connection.createdCustomCodes.isEmpty)

        for valid in [500, 25_000] {
            sut.uiState.customCodeDraft.redemptionLimit = valid
            XCTAssertTrue(sut.uiState.customCodeDraft.isValid, "\(valid)")
            let created = await sut.createCustomCode()
            XCTAssertTrue(created)
            sut.presentCustomCodeForm()
            sut.uiState.customCodeDraft.code = "FRIENDS"
        }
        XCTAssertEqual(connection.createdCustomCodes.map(\.numberOfCodes), [500, 25_000])
    }

    /// Regression: Apple refused a limit of 10 and accepted 500; the field starts there.
    func testCustomCodeLimitStartsAt500() {
        let sut = makeSUT()
        sut.presentCustomCodeForm()
        XCTAssertEqual(sut.uiState.customCodeDraft.redemptionLimit, 500)
        XCTAssertEqual(OfferCodeCustomCodeDraft(now: now).redemptionLimit, 500)
        XCTAssertEqual(OfferCodeCustomCodeDraft.redemptionRange, 500...25_000)
    }

    /// Regression: Apple caps expirations at 6 months after creation.
    func testExpirationIsCappedAtSixMonths() {
        let calendar = Calendar.current
        let range = OfferCodeExpirationLimit.range(from: now)
        XCTAssertEqual(calendar.startOfDay(for: range.upperBound),
                       calendar.startOfDay(for: calendar.date(byAdding: .month, value: 6, to: now)!))
        XCTAssertGreaterThan(range.lowerBound, now)

        var custom = OfferCodeCustomCodeDraft(now: now)
        custom.code = "FRIENDS"
        custom.hasExpiration = true
        XCTAssertTrue(custom.isValid, "the default (+1 month) is inside the cap")
        XCTAssertEqual(custom.expirationRange, range)
        custom.expirationDate = calendar.date(byAdding: .month, value: 7, to: now)!
        XCTAssertFalse(custom.isValid)
        custom.hasExpiration = false
        XCTAssertTrue(custom.isValid, "a custom code may have no expiration")

        var batch = OfferCodeBatchDraft(now: now)
        XCTAssertTrue(batch.isValid)
        XCTAssertEqual(batch.expirationRange, range)
        batch.expirationDate = calendar.date(byAdding: .month, value: 7, to: now)!
        XCTAssertFalse(batch.isValid)
        batch.expirationDate = range.upperBound
        XCTAssertTrue(batch.isValid)
    }

    func testNumberFieldParsing() {
        XCTAssertEqual(StackNumberFieldRow.parse("100"), 100)
        XCTAssertNil(StackNumberFieldRow.parse(""))
        XCTAssertEqual(StackNumberFieldRow.parse("1.000"), 1000, "only digits count")
        XCTAssertNil(StackNumberFieldRow.parse("1234567890"), "too long")
    }

    func testCreateCustomCodeSendsTheNormalizedCodeAndExpiration() async {
        let sut = makeSUT()
        sut.presentCustomCodeForm()
        XCTAssertTrue(sut.uiState.showCustomCodeForm)
        sut.uiState.customCodeDraft.code = "friends"
        sut.uiState.customCodeDraft.redemptionLimit = 600
        sut.uiState.customCodeDraft.hasExpiration = true
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        sut.uiState.customCodeDraft.expirationDate = calendar.date(from: DateComponents(year: 2027, month: 2, day: 14, hour: 12)) ?? now

        let created = await sut.createCustomCode()

        XCTAssertTrue(created)
        XCTAssertEqual(connection.createdCustomCodes, [.init(offerCodeId: "offer-1", code: "FRIENDS", numberOfCodes: 600, expirationDate: "2027-02-14")])
        XCTAssertFalse(sut.uiState.showCustomCodeForm)
        XCTAssertEqual(sut.uiState.customCodes.first?.id, "custom-new")
        XCTAssertEqual(analytics.results(of: .createCustomOfferCode), [.success])
    }

    func testCreateCustomCodeWithoutExpirationSendsNil() async {
        let sut = makeSUT()
        sut.presentCustomCodeForm()
        sut.uiState.customCodeDraft.code = "FRIENDS"

        _ = await sut.createCustomCode()

        XCTAssertEqual(connection.createdCustomCodes.first?.expirationDate, nil)
    }

    func testCreateCustomCodeFailureKeepsTheFormOpen() async {
        connection.createError = StackError.Http(status: 409, message: "")
        let sut = makeSUT()
        sut.presentCustomCodeForm()
        sut.uiState.customCodeDraft.code = "TAKEN"

        let created = await sut.createCustomCode()

        XCTAssertFalse(created)
        XCTAssertTrue(sut.uiState.showCustomCodeForm)
        XCTAssertNotNil(sut.uiState.customCodeError)
        XCTAssertEqual(analytics.results(of: .createCustomOfferCode), [.failure])
    }

    func testNoNewCodesOnAnInactiveOffer() {
        let sut = makeSUT(offer: .stub(id: "offer-1", isActive: false))

        sut.presentCustomCodeForm()
        sut.presentBatchForm()

        XCTAssertFalse(sut.uiState.canAddCodes)
        XCTAssertFalse(sut.uiState.showCustomCodeForm)
        XCTAssertFalse(sut.uiState.showBatchForm)
    }

    func testShareTextHasTheCodeAndTheRedemptionLink() {
        let sut = makeSUT()

        let text = sut.shareText(for: code("friends"))

        XCTAssertEqual(text?.contains("FRIENDS"), true)
        XCTAssertEqual(text?.contains("https://apps.apple.com/redeem?ctx=offercodes&id=app-1&code=FRIENDS"), true)
    }

    // MARK: - Batches

    func testBatchDraftEnforcesTheProductionLimits() {
        var draft = OfferCodeBatchDraft(now: now)
        XCTAssertTrue(draft.isValid)
        draft.numberOfCodes = 499
        XCTAssertFalse(draft.isValid)
        draft.numberOfCodes = 25_001
        XCTAssertFalse(draft.isValid)
        draft.numberOfCodes = 25_000
        XCTAssertTrue(draft.isValid)
        draft.numberOfCodes = nil
        XCTAssertFalse(draft.isValid, "an empty field")
    }

    /// Regression: an empty or out-of-range typed batch size never reaches the API.
    func testTypedBatchSizeOutOfRangeDoesNotCreate() async {
        let sut = makeSUT()
        sut.presentBatchForm()
        sut.uiState.batchDraft.numberOfCodes = 120

        let created = await sut.createBatch()

        XCTAssertFalse(created)
        XCTAssertTrue(connection.createdBatches.isEmpty)
        XCTAssertEqual(sut.uiState.batchDraft.numberOfCodes, 120)
    }

    // MARK: - Offer count refresh

    /// Regression: after a custom code is created, the offer (its code count)
    /// is read again and the list is told.
    func testCreatingACustomCodeReloadsTheOfferCount() async {
        connection.offersBySubscription = ["monthly": [.stub(id: "other"), .stub(id: "offer-1", name: "Friends", total: 10)]]
        let sut = makeSUT(offer: .stub(id: "offer-1", name: "Friends", total: 0))
        let expectation = expectation(forNotification: .offerCodeDidChange, object: nil, notificationCenter: notificationCenter)
        sut.presentCustomCodeForm()
        sut.uiState.customCodeDraft.code = "FRIENDS"

        let created = await sut.createCustomCode()

        XCTAssertTrue(created)
        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(connection.offerRequests, ["monthly"])
        XCTAssertEqual(sut.uiState.offer.totalNumberOfCodes, 10)
    }

    func testCreatingABatchReloadsTheOfferCount() async {
        connection.offersBySubscription = ["monthly": [.stub(id: "offer-1", name: "Friends", total: 500)]]
        let sut = makeSUT(offer: .stub(id: "offer-1", name: "Friends", total: 0))
        sut.presentBatchForm()

        _ = await sut.createBatch()

        XCTAssertEqual(sut.uiState.offer.totalNumberOfCodes, 500)
    }

    func testLoadReloadsTheOfferCount() async {
        connection.offersBySubscription = ["monthly": [.stub(id: "offer-1", name: "Friends", total: 42)]]
        let sut = makeSUT(offer: .stub(id: "offer-1", name: "Friends", total: 0))

        await sut.refresh()

        XCTAssertEqual(sut.uiState.offer.totalNumberOfCodes, 42)
        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    /// Regression: a failed offer read after a create keeps the create a success.
    func testOfferReloadFailureKeepsTheCreateASuccess() async {
        connection.offersError = StackError.Network(message: "offline")
        let sut = makeSUT(offer: .stub(id: "offer-1", name: "Friends", total: 0))
        sut.presentCustomCodeForm()
        sut.uiState.customCodeDraft.code = "FRIENDS"

        let created = await sut.createCustomCode()

        XCTAssertTrue(created)
        XCTAssertFalse(sut.uiState.showCustomCodeForm)
        XCTAssertNil(sut.uiState.customCodeError)
        XCTAssertEqual(sut.uiState.customCodes.first?.id, "custom-new")
        XCTAssertEqual(sut.uiState.offer.totalNumberOfCodes, 0)
        XCTAssertEqual(analytics.results(of: .createCustomOfferCode), [.success])
    }

    func testOfferReloadFailureKeepsTheLoadASuccess() async {
        connection.offersError = StackError.Network(message: "offline")
        connection.customCodes = [code("c1")]
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.customCodes.map(\.id), ["c1"])
    }

    func testCreateBatch() async {
        let sut = makeSUT()
        sut.presentBatchForm()
        sut.uiState.batchDraft.numberOfCodes = 1_000

        let created = await sut.createBatch()

        XCTAssertTrue(created)
        XCTAssertEqual(connection.createdBatches.first?.numberOfCodes, 1_000)
        XCTAssertEqual(connection.createdBatches.first?.expirationDate.count, 10)
        XCTAssertEqual(sut.uiState.batches.map(\.id), ["batch-new"])
        XCTAssertFalse(sut.uiState.showBatchForm)
        XCTAssertEqual(analytics.results(of: .createOfferCodeBatch), [.success])
    }

    func testShareBatchWritesACSVAndCleansUp() async throws {
        connection.codeValues = ["AAA111", " BBB222 ", ""]
        let sut = makeSUT()

        await sut.shareBatch(batch("b1"))

        let item = try XCTUnwrap(sut.uiState.shareItem)
        XCTAssertEqual(item.count, 2)
        XCTAssertEqual(try String(contentsOf: item.fileURL, encoding: .utf8), "code\nAAA111\nBBB222\n")
        XCTAssertNil(sut.uiState.preparingShareBatchId)
        XCTAssertEqual(analytics.results(of: .shareOfferCodeBatch), [.success])

        sut.shareDidFinish()

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.fileURL.path))
    }

    func testShareBatchWithoutValuesSaysTheyAreNotReady() async {
        let sut = makeSUT()

        await sut.shareBatch(batch("b1"))

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertNotNil(sut.uiState.shareError)
        XCTAssertEqual(analytics.results(of: .shareOfferCodeBatch), [.failure])
    }

    // MARK: - Deactivate

    func testDeactivateOfferMarksEverythingInactiveAndNotifies() async {
        connection.customCodes = [code("c1")]
        connection.batches = [batch("b1")]
        let sut = makeSUT()
        await sut.load()
        let expectation = expectation(forNotification: .offerCodeDidChange, object: nil, notificationCenter: notificationCenter)

        sut.requestDeactivation(.offer(sut.uiState.offer))
        XCTAssertNotNil(sut.uiState.pendingDeactivation)
        await sut.deactivate(.offer(sut.uiState.offer))

        await fulfillment(of: [expectation], timeout: 1)
        XCTAssertEqual(connection.deactivatedOffers, ["offer-1"])
        XCTAssertFalse(sut.uiState.offer.isActive)
        XCTAssertTrue(sut.uiState.customCodes.allSatisfy { !$0.isActive })
        XCTAssertTrue(sut.uiState.batches.allSatisfy { !$0.isActive })
        XCTAssertNil(sut.uiState.pendingDeactivation)
        XCTAssertEqual(analytics.taps(of: .confirmDeactivate).count, 1)
        XCTAssertEqual(analytics.results(of: .deactivateOfferCode), [.success])
    }

    func testDeactivateCustomCodeAndBatch() async {
        connection.customCodes = [code("c1")]
        connection.batches = [batch("b1")]
        let sut = makeSUT()
        await sut.load()

        await sut.deactivate(.customCode(sut.uiState.customCodes[0]))
        await sut.deactivate(.batch(sut.uiState.batches[0]))

        XCTAssertEqual(connection.deactivatedCustomCodes, ["c1"])
        XCTAssertEqual(connection.deactivatedBatches, ["b1"])
        XCTAssertEqual(sut.uiState.customCodes.first?.isActive, false)
        XCTAssertEqual(sut.uiState.batches.first?.isActive, false)
        XCTAssertTrue(sut.uiState.offer.isActive)
    }

    func testDeactivateFailureShowsTheError() async {
        connection.deactivateError = StackError.Http(status: 403, message: "")
        let sut = makeSUT()

        await sut.deactivate(.offer(sut.uiState.offer))

        XCTAssertEqual(sut.uiState.actionError, OfferCodeErrorMessage.forbidden)
        XCTAssertTrue(sut.uiState.offer.isActive)
        XCTAssertEqual(analytics.results(of: .deactivateOfferCode), [.failure])
    }

    func testViewerCannotDeactivate() {
        let sut = makeSUT(account: AccountModel(name: "Viewer", providerType: .apple, rules: AccountRules(apps: [.view])))

        sut.requestDeactivation(.offer(sut.uiState.offer))

        XCTAssertNil(sut.uiState.pendingDeactivation)
    }

    func testDeactivationConfirmationIsDestructive() {
        let confirmation = OfferCodeDeactivation.offer(.stub(id: "o")).confirmation
        XCTAssertTrue(confirmation.isDestructive)
    }
}
