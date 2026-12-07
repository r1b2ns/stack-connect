import XCTest
@testable import StackConnect

@MainActor
final class AuthenticatorAddFlowTests: XCTestCase {

    private let validURI = "otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP"

    // MARK: - Suggestions

    func testSuggestionsAreSignInAccountsWithoutALinkedCode() async {
        let appleId = AccountModel(id: "apple.id", name: "Dana (Apple ID)", providerType: .apple, authMethod: .appleIdSignIn)
        let linkedAppleId = AccountModel(id: "apple.linked", name: "Jordan", providerType: .apple, authMethod: .appleIdSignIn)
        let google = AccountModel(id: "google", name: "Northwind Firebase", providerType: .firebase, authMethod: .googleSignIn)
        let apiKey = AccountModel(id: "key", name: "Northwind Labs", providerType: .apple)
        let store = MockAuthenticatorStore(accounts: [AuthenticatorFixtures.account("Apple ID", order: 0, link: "apple.linked")])
        let sut = AuthenticatorAddViewModel(
            store: store,
            linkableAccounts: MockAuthenticatorLinkableAccounts(accounts: [appleId, linkedAppleId, google, apiKey]),
            imageDecoder: StubQRImageDecoder()
        )

        await sut.load()

        XCTAssertEqual(sut.uiState.suggestions.map(\.accountId), ["apple.id", "google"])
        XCTAssertEqual(sut.uiState.suggestions.map(\.issuer), ["Apple ID", "Google"])
    }

    func testNoSuggestionsWithoutSignInAccounts() async {
        let sut = AuthenticatorAddViewModel(
            store: MockAuthenticatorStore(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(accounts: [AccountModel(id: "key", name: "Key", providerType: .apple)]),
            imageDecoder: StubQRImageDecoder()
        )

        await sut.load()

        XCTAssertTrue(sut.uiState.suggestions.isEmpty)
    }

    func testPickedPhotoWithACodeGivesADraft() async {
        let sut = AuthenticatorAddViewModel(
            store: MockAuthenticatorStore(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(),
            imageDecoder: StubQRImageDecoder(payloads: [validURI])
        )

        let outcome = await sut.handlePickedImage(Data())

        XCTAssertEqual(outcome?.draft?.issuer, "GitHub")
        XCTAssertNil(sut.uiState.message)
    }

    func testPickedPhotoWithoutACodeExplainsWhy() async {
        let sut = AuthenticatorAddViewModel(
            store: MockAuthenticatorStore(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(),
            imageDecoder: StubQRImageDecoder(payloads: [])
        )

        let outcome = await sut.handlePickedImage(Data())

        XCTAssertNil(outcome)
        XCTAssertNotNil(sut.uiState.message)
    }

    // MARK: - Scanner

    func testCameraDeniedShowsTheDeniedState() async {
        let sut = AuthenticatorScannerViewModel(
            camera: StubCameraAuthorization(access: .undetermined, grantsOnRequest: false),
            imageDecoder: StubQRImageDecoder(),
            hasTorch: { true }
        )

        await sut.checkCameraAccess()

        XCTAssertEqual(sut.uiState.cameraAccess, .denied)
        XCTAssertFalse(sut.uiState.hasTorch)
    }

    func testCameraGrantedOffersTheTorch() async {
        let sut = AuthenticatorScannerViewModel(
            camera: StubCameraAuthorization(access: .undetermined, grantsOnRequest: true),
            imageDecoder: StubQRImageDecoder(),
            hasTorch: { true }
        )

        await sut.checkCameraAccess()
        sut.toggleTorch()

        XCTAssertEqual(sut.uiState.cameraAccess, .authorized)
        XCTAssertTrue(sut.uiState.isTorchOn)
    }

    func testNoCamera() async {
        let sut = AuthenticatorScannerViewModel(
            camera: StubCameraAuthorization(hasCamera: false, access: .unavailable),
            imageDecoder: StubQRImageDecoder(),
            hasTorch: { false }
        )

        await sut.checkCameraAccess()

        XCTAssertEqual(sut.uiState.cameraAccess, .unavailable)
    }

    func testScannedCodeIsAcceptedOnce() {
        let sut = AuthenticatorScannerViewModel(camera: StubCameraAuthorization(), imageDecoder: StubQRImageDecoder(), hasTorch: { false })

        XCTAssertEqual(sut.handleScanned(validURI)?.draft?.issuer, "GitHub")
        XCTAssertNil(sut.handleScanned(validURI), "The camera's next frames are ignored")
    }

    func testScannedHOTPCodeShowsAMessage() {
        let sut = AuthenticatorScannerViewModel(camera: StubCameraAuthorization(), imageDecoder: StubQRImageDecoder(), hasTorch: { false })

        XCTAssertNil(sut.handleScanned("otpauth://hotp/GitHub:alice?secret=JBSWY3DPEHPK3PXP&counter=1"))
        XCTAssertNotNil(sut.uiState.message)
        // A valid code read afterwards still goes through.
        XCTAssertNotNil(sut.handleScanned(validURI))
    }

    // MARK: - Coordinator

    func testConfirmReplacesTheScanner() throws {
        let sut = AuthenticatorAddCoordinator {}
        sut.showScanner()
        let draft = try OTPAuthURIParser.parse(validURI)

        sut.showConfirm(draft)

        XCTAssertEqual(sut.path, [.confirm(draft)])
    }

    // MARK: - Import preview: Back, not Cancel

    /// Regression: the Bitwarden preview showed the system Back chevron and a
    /// Cancel button side by side. Every path pushes the preview on the Add
    /// stack (so there is a Back button), and a pushed preview has no Cancel.
    func testEveryPathPushesTheImportPreviewAboveTheRoot() {
        let result = AuthenticatorImportResult(drafts: [], skipped: [])
        let starts: [(String, (AuthenticatorAddCoordinator) -> Void)] = [
            ("Bitwarden file, from the options", { _ in }),
            ("Add › Choose Photo", { _ in }),
            ("Google import scanner", { $0.showImportScanner() }),
            ("Scan QR Code reading an export", { $0.showScanner() })
        ]
        for (name, start) in starts {
            let sut = AuthenticatorAddCoordinator {}
            start(sut)

            sut.showImportPreview(result, source: .bitwarden)

            // In `path`, so never the stack's root: the system Back is shown.
            XCTAssertEqual(sut.path, [.importPreview(result, source: .bitwarden)], name)
        }
    }

    func testPushedImportPreviewHasNoCancel() {
        let state = AuthenticatorImportPreviewUiState(result: AuthenticatorImportResult(), source: .bitwarden)

        XCTAssertEqual(state.presentation, .pushed, "Pushed is the default")
        XCTAssertFalse(state.showsCancel)
    }

    func testImportPreviewAtTheStackRootShowsCancel() {
        let state = AuthenticatorImportPreviewUiState(result: AuthenticatorImportResult(), source: .googleAuthenticator, presentation: .stackRoot)

        XCTAssertTrue(state.showsCancel)
    }
}

private extension AuthenticatorScanOutcome {
    var draft: AuthenticatorDraft? {
        if case .draft(let draft) = self { return draft }
        return nil
    }
}

private extension AuthenticatorAddPhotoOutcome {
    var draft: AuthenticatorDraft? {
        if case .draft(let draft) = self { return draft }
        return nil
    }
}
