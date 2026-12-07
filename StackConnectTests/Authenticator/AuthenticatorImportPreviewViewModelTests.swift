import XCTest
import StackProtocols
@testable import StackConnect

@MainActor
final class AuthenticatorImportPreviewViewModelTests: XCTestCase {

    private let otherSecret = Data("abcdefghijklmnopqrst".utf8)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func draft(_ issuer: String, account: String = "dana@example.com", secret: Data? = nil) -> AuthenticatorDraft {
        AuthenticatorDraft(issuer: issuer, accountName: account, secret: secret ?? otherSecret)
    }

    private func makeSUT(
        drafts: [AuthenticatorDraft],
        skipped: [AuthenticatorImportSkip] = [],
        store: MockAuthenticatorStore = MockAuthenticatorStore(),
        analytics: MockAnalyticsTracker = MockAnalyticsTracker(),
        source: AuthenticatorImportSource = .bitwarden
    ) -> AuthenticatorImportPreviewViewModel {
        let sut = AuthenticatorImportPreviewViewModel(
            result: AuthenticatorImportResult(drafts: drafts, skipped: skipped),
            source: source,
            store: store,
            analytics: analytics,
            now: { self.now }
        )
        sut.load()
        return sut
    }

    func testEveryNewCodeIsSelectedByDefault() {
        let sut = makeSUT(
            drafts: [draft("GitHub"), draft("AWS")],
            skipped: [AuthenticatorImportSkip(title: "Steam", reason: .steam)]
        )

        XCTAssertEqual(sut.uiState.candidates.map(\.isSelected), [true, true])
        XCTAssertEqual(sut.uiState.selectedCount, 2)
        XCTAssertEqual(sut.uiState.skipped.map(\.title), ["Steam"])
        XCTAssertEqual(sut.uiState.importButtonTitle, "Import 2 codes")
        XCTAssertTrue(sut.uiState.canImport)
    }

    func testDuplicatesAreAlreadyAddedAndUnselected() {
        // Same secret + issuer + account (case and spaces aside) as a saved code.
        let saved = AuthenticatorFixtures.account("GitHub", account: "dana@example.com", order: 0)
        let store = MockAuthenticatorStore(accounts: [saved])
        let sut = makeSUT(
            drafts: [
                draft(" github ", account: "DANA@example.com", secret: AuthenticatorFixtures.secret),
                draft("GitHub", account: "dana@example.com"),          // other secret: new
                draft("GitLab", account: "dana@example.com", secret: AuthenticatorFixtures.secret), // other issuer: new
                draft("AWS"),
                draft("AWS")                                           // repeated in the import
            ],
            store: store
        )

        XCTAssertEqual(sut.uiState.candidates.map(\.isDuplicate), [true, false, false, false, true])
        XCTAssertEqual(sut.uiState.candidates.map(\.isSelected), [false, true, true, true, false])
        XCTAssertEqual(sut.uiState.selectableCount, 3)

        sut.toggle(0)
        XCTAssertFalse(sut.uiState.candidates[0].isSelected, "An already added code can't be selected")
    }

    func testToggleAndSelectAll() {
        let sut = makeSUT(drafts: [draft("GitHub"), draft("AWS")])

        sut.toggle(1)
        XCTAssertEqual(sut.uiState.selectedCount, 1)
        XCTAssertFalse(sut.uiState.areAllSelected)

        sut.setAllSelected(false)
        XCTAssertEqual(sut.uiState.selectedCount, 0)
        XCTAssertFalse(sut.uiState.canImport)

        sut.setAllSelected(true)
        XCTAssertTrue(sut.uiState.areAllSelected)
    }

    func testImportWritesOnlyTheSelectedCodesUnlinkedAfterTheExistingOnes() async {
        let store = MockAuthenticatorStore(accounts: [AuthenticatorFixtures.account("Existing", order: 4, link: "acc")])
        let analytics = MockAnalyticsTracker()
        let sut = makeSUT(
            drafts: [draft("GitHub"), AuthenticatorDraft(issuer: "AWS", accountName: "ops", secret: otherSecret, algorithm: .sha512, digits: 8, period: 60), draft("Skip me")],
            store: store,
            analytics: analytics,
            source: .googleAuthenticator
        )
        sut.toggle(2)

        let count = await sut.importSelected()

        XCTAssertEqual(count, 2, "The toast count")
        XCTAssertEqual(store.savedBatches.count, 1, "One Keychain batch")
        let saved = store.savedBatches[0]
        XCTAssertEqual(saved.map(\.issuer), ["GitHub", "AWS"])
        XCTAssertEqual(saved.map(\.sortOrder), [5, 6])
        XCTAssertTrue(saved.allSatisfy { $0.linkedAccountId == nil }, "Imported codes go to Other services")
        XCTAssertTrue(saved.allSatisfy { $0.createdAt == now })
        XCTAssertEqual(saved[1].algorithm, .sha512)
        XCTAssertEqual(saved[1].digits, 8)
        XCTAssertEqual(saved[1].period, 60)
        XCTAssertEqual(saved[1].accountName, "ops")

        let event = try? XCTUnwrap(analytics.trackedEvents.last)
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.actionName], .string("import_authenticator_codes"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.count], .int(2))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.kind], .string("google_authenticator"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.result], .string("success"))
        let sentValues = event?.parameters.values.map { "\($0)" }.joined() ?? ""
        XCTAssertFalse(sentValues.contains("GitHub"), "No issuer in analytics")
        XCTAssertFalse(sentValues.contains("ops"), "No account in analytics")
    }

    func testImportFailureShowsAnError() async {
        let store = MockAuthenticatorStore()
        store.failsSave = true
        let analytics = MockAnalyticsTracker()
        let sut = makeSUT(drafts: [draft("GitHub")], store: store, analytics: analytics)

        let count = await sut.importSelected()

        XCTAssertNil(count)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.uiState.isImporting)
        XCTAssertEqual(analytics.trackedEvents.last?.parameters[AnalyticsParameterKey.result], .string("failure"))
    }

    func testNothingSelectedImportsNothing() async {
        let store = MockAuthenticatorStore()
        let sut = makeSUT(drafts: [draft("GitHub")], store: store)
        sut.toggle(0)

        let count = await sut.importSelected()

        XCTAssertNil(count)
        XCTAssertTrue(store.savedBatches.isEmpty)
    }

    func testLoadKeepsTheUsersPicksWhenTheScreenReappears() {
        let sut = makeSUT(drafts: [draft("GitHub")])
        sut.toggle(0)

        sut.load()

        XCTAssertFalse(sut.uiState.candidates[0].isSelected)
    }

    func testTitles() {
        XCTAssertEqual(makeSUT(drafts: [], source: .bitwarden).uiState.title, "Import from Bitwarden")
        XCTAssertEqual(makeSUT(drafts: [], source: .googleAuthenticator).uiState.title, "Import from Google Authenticator")
    }

    // MARK: - Bitwarden file in the Add sheet

    private struct StubFileReader: AuthenticatorImportFileReading {
        var data: Data?
        func read(_ url: URL) throws -> Data {
            guard let data else { throw CocoaError(.fileReadNoPermission) }
            return data
        }
    }

    private func makeAddViewModel(file: String?, analytics: MockAnalyticsTracker) -> AuthenticatorAddViewModel {
        AuthenticatorAddViewModel(
            store: MockAuthenticatorStore(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(),
            imageDecoder: StubQRImageDecoder(),
            fileReader: StubFileReader(data: file.map { Data($0.utf8) }),
            analytics: analytics
        )
    }

    func testBitwardenFileGivesItsCodes() async {
        let analytics = MockAnalyticsTracker()
        let sut = makeAddViewModel(file: #"{"encrypted":false,"items":[{"name":"GitHub","login":{"totp":"JBSWY3DPEHPK3PXP"}}]}"#, analytics: analytics)

        let result = await sut.handleBitwardenFile(URL(fileURLWithPath: "/tmp/export.json"))

        XCTAssertEqual(result?.drafts.map(\.issuer), ["GitHub"])
        XCTAssertNil(sut.uiState.message)
        XCTAssertEqual(analytics.trackedEvents.last?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testEncryptedBitwardenFileExplainsHowToExport() async {
        let analytics = MockAnalyticsTracker()
        let sut = makeAddViewModel(file: #"{"encrypted":true,"passwordProtected":true,"data":"2.x"}"#, analytics: analytics)

        let result = await sut.handleBitwardenFile(URL(fileURLWithPath: "/tmp/export.json"))

        XCTAssertNil(result)
        XCTAssertEqual(sut.uiState.message, BitwardenExportParser.message(for: BitwardenExportParser.ParseError.encrypted))
        XCTAssertEqual(analytics.trackedEvents.last?.parameters[AnalyticsParameterKey.errorCategory], .string("validation"))
    }

    func testBitwardenFileWithoutCodesOrUnreadable() async {
        let empty = makeAddViewModel(file: #"{"encrypted":false,"items":[]}"#, analytics: MockAnalyticsTracker())
        let emptyResult = await empty.handleBitwardenFile(URL(fileURLWithPath: "/tmp/export.json"))
        XCTAssertNil(emptyResult)
        XCTAssertNotNil(empty.uiState.message)

        let unreadable = makeAddViewModel(file: nil, analytics: MockAnalyticsTracker())
        let unreadableResult = await unreadable.handleBitwardenFile(URL(fileURLWithPath: "/tmp/export.json"))
        XCTAssertNil(unreadableResult)
        XCTAssertNotNil(unreadable.uiState.message)
        XCTAssertFalse(unreadable.uiState.isReadingFile)
    }
}
