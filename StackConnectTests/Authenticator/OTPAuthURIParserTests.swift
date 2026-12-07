import XCTest
@testable import StackConnect

final class OTPAuthURIParserTests: XCTestCase {

    func testFullURI() throws {
        let draft = try OTPAuthURIParser.parse(
            "otpauth://totp/ACME%20Co:john.doe@email.com?secret=HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ&issuer=ACME%20Co&algorithm=SHA256&digits=8&period=60"
        )
        XCTAssertEqual(draft.issuer, "ACME Co")
        XCTAssertEqual(draft.accountName, "john.doe@email.com")
        XCTAssertEqual(draft.secret, try Base32.decode("HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ"))
        XCTAssertEqual(draft.algorithm, .sha256)
        XCTAssertEqual(draft.digits, 8)
        XCTAssertEqual(draft.period, 60)
    }

    func testDefaultsWhenParametersAreMissing() throws {
        let draft = try OTPAuthURIParser.parse("otpauth://totp/alice@example.com?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(draft.issuer, "")
        XCTAssertEqual(draft.accountName, "alice@example.com")
        XCTAssertEqual(draft.algorithm, .sha1)
        XCTAssertEqual(draft.digits, 6)
        XCTAssertEqual(draft.period, 30)
    }

    func testIssuerParameterWinsOverLabelPrefix() throws {
        let draft = try OTPAuthURIParser.parse("otpauth://totp/Old%20Name:alice?secret=JBSWY3DPEHPK3PXP&issuer=GitHub")
        XCTAssertEqual(draft.issuer, "GitHub")
        XCTAssertEqual(draft.accountName, "alice")
    }

    func testIssuerFromLabelPrefixWhenNoParameter() throws {
        let draft = try OTPAuthURIParser.parse("otpauth://totp/Expo:dana.whitfield?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(draft.issuer, "Expo")
        XCTAssertEqual(draft.accountName, "dana.whitfield")
    }

    func testPercentEncodedCharactersAreDecoded() throws {
        let draft = try OTPAuthURIParser.parse("otpauth://totp/Caf%C3%A9%20%26%20Co%3Ajos%C3%A9%2Bdev%40example.com?secret=jbswy3dpehpk3pxp&issuer=Caf%C3%A9%20%26%20Co")
        XCTAssertEqual(draft.issuer, "Café & Co")
        XCTAssertEqual(draft.accountName, "josé+dev@example.com")
    }

    func testUnencodedSpacesAreTolerated() throws {
        let draft = try OTPAuthURIParser.parse("otpauth://totp/My Service:me?secret=JBSWY3DPEHPK3PXP")
        XCTAssertEqual(draft.issuer, "My Service")
        XCTAssertEqual(draft.accountName, "me")
    }

    func testMissingSecretIsRefused() {
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://totp/GitHub:alice?issuer=GitHub")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .missingSecret)
        }
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://totp/GitHub:alice?secret=")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .missingSecret)
        }
    }

    func testInvalidSecretIsRefused() {
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://totp/GitHub:alice?secret=NOT-BASE32-1890")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .invalidSecret)
        }
    }

    func testHOTPIsUnsupported() {
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://hotp/GitHub:alice?secret=JBSWY3DPEHPK3PXP&counter=0")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .unsupportedType("hotp"))
            XCTAssertEqual(OTPAuthURIParser.message(for: error), String(localized: "Counter-based (HOTP) codes aren't supported yet.", comment: "Authenticator: a scanned QR code is an HOTP setup code."))
        }
    }

    func testOtherURIsAreRefused() {
        for string in ["https://github.com", "otpauth-migration://offline?data=abc", "just text", ""] {
            XCTAssertThrowsError(try OTPAuthURIParser.parse(string), string) { error in
                XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .notOTPAuth, string)
            }
        }
    }

    func testUnsupportedParametersAreRefused() {
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&algorithm=MD5")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .unsupportedAlgorithm("MD5"))
        }
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&digits=7")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .unsupportedDigits("7"))
        }
        XCTAssertThrowsError(try OTPAuthURIParser.parse("otpauth://totp/a?secret=JBSWY3DPEHPK3PXP&period=0")) { error in
            XCTAssertEqual(error as? OTPAuthURIParser.ParseError, .unsupportedPeriod("0"))
        }
    }

    func testPayloadResolverPicksTheFirstValidCode() {
        let outcome = AuthenticatorQRPayloadResolver.resolve([
            "https://example.com",
            "otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP"
        ])
        guard case .draft(let draft) = outcome else { return XCTFail("Expected a draft, got \(outcome)") }
        XCTAssertEqual(draft.issuer, "GitHub")

        if case .draft = AuthenticatorQRPayloadResolver.resolve([]) {
            XCTFail("No payload is a failure")
        }
    }
}
