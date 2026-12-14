import XCTest
import SwiftUI
@testable import StackConnect

/// The code host token field (`StackRevealableSecureField`): what a paste
/// puts in it, its eye, and the buttons it reports.
@MainActor
final class CodeHostTokenFieldTests: XCTestCase {

    func testAPasteIsTrimmedOfSurroundingWhitespaceAndNewlines() {
        XCTAssertEqual(StackRevealableSecureField.cleanedPaste("  ghp_abc123\n"), "ghp_abc123")
        XCTAssertEqual(StackRevealableSecureField.cleanedPaste("\t glpat-xyz \r\n"), "glpat-xyz")
        XCTAssertEqual(StackRevealableSecureField.cleanedPaste("token"), "token")
        XCTAssertEqual(StackRevealableSecureField.cleanedPaste(" \n "), "")
    }

    func testAPasteKeepsInnerCharacters() {
        XCTAssertEqual(StackRevealableSecureField.cleanedPaste(" a b\nc "), "a b\nc")
    }

    func testTheEyeShowsTheActionAvailable() {
        XCTAssertEqual(StackRevealableSecureField.systemImage(isRevealed: false), "eye")
        XCTAssertEqual(StackRevealableSecureField.systemImage(isRevealed: true), "eye.slash")
    }

    func testTheFieldStartsHiddenAndKeepsTheBinding() {
        var token = "secret"
        let field = StackRevealableSecureField(
            title: "Paste the token",
            text: Binding(get: { token }, set: { token = $0 }),
            trackingScreen: .accountWizardCredentials,
            revealButton: .revealToken,
            pasteButton: .pasteToken,
            identifier: "codeHost.token"
        )

        XCTAssertEqual(field.text, "secret")
        XCTAssertEqual(field.revealButton, .revealToken)
        XCTAssertEqual(field.pasteButton, .pasteToken)
        XCTAssertEqual(field.showLabel, "Show Token")
        XCTAssertEqual(field.hideLabel, "Hide Token")
    }

    func testTheTokenButtonsHaveTheirOwnStableCases() {
        XCTAssertEqual(AnalyticsButton.pasteToken.rawValue, "paste_token")
        XCTAssertEqual(AnalyticsButton.revealToken.rawValue, "reveal_token")
        XCTAssertNotEqual(AnalyticsButton.pasteToken, .paste)
        XCTAssertNotEqual(AnalyticsButton.pasteToken, .tutorialPasteToken)
        XCTAssertNotEqual(AnalyticsButton.revealToken, .togglePasswordVisibility)
    }

    func testAPasteDeliversTheFirstString() {
        XCTAssertEqual(StackPasteButton.firstPastedString(["ghp_abc", "other"]), "ghp_abc")
        XCTAssertNil(StackPasteButton.firstPastedString([]))
    }

    func testAPasteIsReportedOnceAndHandedOverOnTheMainActor() async {
        let analytics = MockAnalyticsTracker()
        let delivered = expectation(description: "onPaste")
        var pasted: String?

        StackPasteButton.handlePaste(["  ghp_abc\n"], button: .pasteToken, on: .accountWizardCredentials, analytics: analytics) {
            pasted = StackRevealableSecureField.cleanedPaste($0)
            delivered.fulfill()
        }
        await fulfillment(of: [delivered], timeout: 2)

        XCTAssertEqual(pasted, "ghp_abc")
        XCTAssertEqual(analytics.trackedEvents, [.buttonTap(.pasteToken, on: .accountWizardCredentials)],
                       "Only the tap is reported, never the content")
    }

    func testAnEmptyPasteDoesNothing() async throws {
        let analytics = MockAnalyticsTracker()
        var called = false

        StackPasteButton.handlePaste([], button: .paste, on: .accountWizardCredentials, analytics: analytics) { _ in called = true }
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertFalse(called)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)
    }

    func testThePasteButtonReportsPasteByDefault() {
        XCTAssertEqual(StackPasteButton(onPaste: { _ in }).button, .paste)
        XCTAssertEqual(StackPasteButton(trackingScreen: .accountWizardCredentials, button: .pasteToken, onPaste: { _ in }).button, .pasteToken)
    }
}
