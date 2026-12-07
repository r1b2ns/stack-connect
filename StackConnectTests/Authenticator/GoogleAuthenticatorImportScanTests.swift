import XCTest
@testable import StackConnect

/// Collecting the QR codes of a Google Authenticator export: the batch
/// collector, and the scanner in import mode (and in add mode, when it reads
/// an export code).
@MainActor
final class GoogleAuthenticatorImportScanTests: XCTestCase {

    private typealias Fixture = MigrationPayloadFixture

    private func link(_ issuer: String, size: Int, index: Int, id: Int) -> String {
        Fixture.link(Fixture.payload([.init(name: "\(issuer):dana")], batchSize: size, batchIndex: index, batchId: id))
    }

    private func batch(_ issuer: String, size: Int, index: Int, id: Int) throws -> GoogleAuthenticatorMigrationBatch {
        try GoogleAuthenticatorMigrationParser.parse(link(issuer, size: size, index: index, id: id))
    }

    private func makeScanner(
        mode: AuthenticatorScannerMode = .googleImport,
        seed: GoogleAuthenticatorMigrationBatch? = nil,
        photoPayloads: [String] = []
    ) -> AuthenticatorScannerViewModel {
        AuthenticatorScannerViewModel(
            mode: mode,
            seed: seed,
            camera: StubCameraAuthorization(hasCamera: false, access: .unavailable),
            imageDecoder: StubQRImageDecoder(payloads: photoPayloads),
            hasTorch: { false }
        )
    }

    // MARK: - Collector

    func testCollectorCompletesWhenEveryBatchIsRead() throws {
        var sut = GoogleAuthenticatorBatchCollector()

        XCTAssertEqual(sut.add(try batch("C", size: 3, index: 2, id: 7)), .added)
        XCTAssertEqual(sut.scannedCount, 1)
        XCTAssertFalse(sut.isComplete)
        XCTAssertEqual(sut.add(try batch("A", size: 3, index: 0, id: 7)), .added)
        XCTAssertEqual(sut.add(try batch("A", size: 3, index: 0, id: 7)), .alreadyScanned)
        XCTAssertEqual(sut.scannedCount, 2)
        XCTAssertFalse(sut.isComplete)
        XCTAssertEqual(sut.add(try batch("B", size: 3, index: 1, id: 7)), .added)

        XCTAssertTrue(sut.isComplete)
        XCTAssertEqual(sut.batchSize, 3)
        XCTAssertEqual(sut.result.drafts.map(\.issuer), ["A", "B", "C"], "Codes come back in export order")
    }

    func testCollectorIgnoresACodeOfAnotherExport() throws {
        var sut = GoogleAuthenticatorBatchCollector()
        _ = sut.add(try batch("A", size: 2, index: 0, id: 7))

        XCTAssertEqual(sut.add(try batch("X", size: 2, index: 1, id: 8)), .differentExport)

        XCTAssertEqual(sut.batchId, 7, "The first export is kept")
        XCTAssertEqual(sut.scannedCount, 1)
        XCTAssertEqual(sut.result.drafts.map(\.issuer), ["A"])
    }

    func testCollectorRefusesAnIndexOutsideTheExport() throws {
        var sut = GoogleAuthenticatorBatchCollector()
        _ = sut.add(try batch("A", size: 2, index: 0, id: 7))

        XCTAssertEqual(sut.add(try batch("Z", size: 2, index: 5, id: 7)), .differentExport)
        XCTAssertFalse(sut.isComplete)
    }

    func testSingleCodeExportIsCompleteAtOnce() throws {
        var sut = GoogleAuthenticatorBatchCollector()

        XCTAssertEqual(sut.add(try batch("A", size: 1, index: 0, id: 0)), .added)

        XCTAssertTrue(sut.isComplete)
    }

    // MARK: - Scanner, import mode

    func testScannerShowsProgressThenOpensThePreview() {
        let sut = makeScanner()
        XCTAssertTrue(sut.uiState.isImporting)
        XCTAssertNil(sut.uiState.importProgress)

        XCTAssertNil(sut.handleScanned(link("A", size: 3, index: 0, id: 4)))
        XCTAssertEqual(sut.uiState.importScannedCount, 1)
        XCTAssertEqual(sut.uiState.importTotalCount, 3)
        XCTAssertEqual(sut.uiState.importProgress, "1 of 3 codes scanned")
        XCTAssertTrue(sut.uiState.canFinishImportEarly)

        XCTAssertNil(sut.handleScanned(link("A", size: 3, index: 0, id: 4)), "The same code again changes nothing")
        XCTAssertNil(sut.handleScanned(link("B", size: 3, index: 1, id: 4)))
        XCTAssertEqual(sut.uiState.importProgress, "2 of 3 codes scanned")

        guard case .importReady(let result) = sut.handleScanned(link("C", size: 3, index: 2, id: 4)) else {
            return XCTFail("The last code completes the export")
        }
        XCTAssertEqual(result.drafts.map(\.issuer), ["A", "B", "C"])
        XCTAssertNil(sut.handleScanned(link("C", size: 3, index: 2, id: 4)), "Later frames are ignored")
    }

    func testScannerIgnoresAnotherExportWithAMessage() {
        let sut = makeScanner()
        _ = sut.handleScanned(link("A", size: 2, index: 0, id: 4))

        XCTAssertNil(sut.handleScanned(link("X", size: 2, index: 1, id: 9)))

        XCTAssertNotNil(sut.uiState.message)
        XCTAssertEqual(sut.uiState.importScannedCount, 1, "Progress is kept")

        // The right code still completes the export, and clears the message.
        guard case .importReady(let result) = sut.handleScanned(link("B", size: 2, index: 1, id: 4)) else {
            return XCTFail("The export completes")
        }
        XCTAssertEqual(result.drafts.map(\.issuer), ["A", "B"])
        XCTAssertNil(sut.uiState.message)
    }

    func testFinishEarlyReturnsTheCodesReadSoFar() {
        let sut = makeScanner()
        XCTAssertNil(sut.finishImportEarly(), "Nothing read yet")
        _ = sut.handleScanned(link("A", size: 3, index: 0, id: 4))

        let result = sut.finishImportEarly()

        XCTAssertEqual(result?.drafts.map(\.issuer), ["A"])
        XCTAssertNil(sut.handleScanned(link("B", size: 3, index: 1, id: 4)), "Scanning stops")
    }

    func testImportModeRefusesASetupCode() {
        let sut = makeScanner()

        XCTAssertNil(sut.handleScanned("otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP"))

        XCTAssertNotNil(sut.uiState.message)
    }

    func testImportModeTitle() {
        XCTAssertEqual(makeScanner().uiState.title, "Import from Google Authenticator")
        XCTAssertEqual(makeScanner(mode: .add).uiState.title, "Scan QR Code")
    }

    func testSeededScannerStartsWithTheProgress() throws {
        let sut = makeScanner(seed: try batch("A", size: 2, index: 0, id: 4))

        XCTAssertEqual(sut.uiState.importProgress, "1 of 2 codes scanned")
        guard case .importReady(let result) = sut.handleScanned(link("B", size: 2, index: 1, id: 4)) else {
            return XCTFail("The export completes")
        }
        XCTAssertEqual(result.drafts.map(\.issuer), ["A", "B"])
    }

    func testPhotoOfAnExportCodeIsCollected() async {
        let sut = makeScanner(photoPayloads: [link("A", size: 1, index: 0, id: 0)])

        let outcome = await sut.handlePickedImage(Data())

        guard case .importReady(let result) = outcome else { return XCTFail("A single-code export completes") }
        XCTAssertEqual(result.drafts.map(\.issuer), ["A"])
    }

    func testPhotoWithoutACodeExplainsWhy() async {
        let sut = makeScanner(photoPayloads: [])

        let outcome = await sut.handlePickedImage(Data())

        XCTAssertNil(outcome)
        XCTAssertNotNil(sut.uiState.message)
    }

    func testMalformedExportCodeShowsAMessage() {
        let sut = makeScanner()

        XCTAssertNil(sut.handleScanned("otpauth-migration://offline?data=AAAA"))

        XCTAssertNotNil(sut.uiState.message)
        XCTAssertEqual(sut.uiState.importScannedCount, 0)
    }

    // MARK: - Scanner, add mode

    func testAddModeRoutesAnExportCodeToTheImport() {
        let sut = makeScanner(mode: .add)
        XCTAssertFalse(sut.uiState.isImporting)

        XCTAssertNil(sut.handleScanned(link("A", size: 2, index: 0, id: 4)))
        XCTAssertTrue(sut.uiState.isImporting, "Reading an export code switches to importing")
        XCTAssertEqual(sut.uiState.title, "Import from Google Authenticator")

        guard case .importReady(let result) = sut.handleScanned(link("B", size: 2, index: 1, id: 4)) else {
            return XCTFail("The export completes")
        }
        XCTAssertEqual(result.drafts.count, 2)
    }

    func testAddModeSingleExportCodeOpensThePreviewAtOnce() {
        let sut = makeScanner(mode: .add)

        guard case .importReady = sut.handleScanned(link("A", size: 1, index: 0, id: 0)) else {
            return XCTFail("A single-code export goes straight to the preview")
        }
    }

    // MARK: - Add sheet's Choose Photo

    func testAddPhotoWithASingleExportCodeOpensThePreview() async {
        let sut = AuthenticatorAddViewModel(
            store: MockAuthenticatorStore(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(),
            imageDecoder: StubQRImageDecoder(payloads: [link("A", size: 1, index: 0, id: 0)]),
            analytics: MockAnalyticsTracker()
        )

        guard case .importPreview(let result) = await sut.handlePickedImage(Data()) else {
            return XCTFail("The import preview")
        }
        XCTAssertEqual(result.drafts.map(\.issuer), ["A"])
    }

    func testAddPhotoWithAMultiCodeExportOpensTheImportScanner() async {
        let sut = AuthenticatorAddViewModel(
            store: MockAuthenticatorStore(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(),
            imageDecoder: StubQRImageDecoder(payloads: [link("A", size: 3, index: 0, id: 4)]),
            analytics: MockAnalyticsTracker()
        )

        guard case .importScanner(let seed) = await sut.handlePickedImage(Data()) else {
            return XCTFail("The import scanner, for the other codes")
        }
        XCTAssertEqual(seed.batchSize, 3)
        XCTAssertEqual(seed.batchId, 4)
    }

    // MARK: - Coordinator

    func testPreviewReplacesTheScannerItCameFrom() {
        let sut = AuthenticatorAddCoordinator {}
        sut.showImportScanner()

        sut.showImportPreview(AuthenticatorImportResult(), source: .googleAuthenticator)

        XCTAssertEqual(sut.path, [.importPreview(AuthenticatorImportResult(), source: .googleAuthenticator)])
    }

    func testFinishImportReportsTheCount() {
        var imported: Int?
        let sut = AuthenticatorAddCoordinator(onFinish: {}, onImport: { imported = $0 })

        sut.finishImport(count: 4)

        XCTAssertEqual(imported, 4)
    }
}
