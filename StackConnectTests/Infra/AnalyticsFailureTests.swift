import XCTest
import APIProviderFirebase
import StackCoreRust
import StackProtocols
@testable import StackConnect

/// `AnalyticsFailure`: the HTTP status, the server's machine code (allowlist
/// only) and the error type sent with onboarding failures, never any text.
final class AnalyticsFailureTests: XCTestCase {

    // MARK: - Safe code

    func testSafeCodeAllowsMachineCodesOnly() {
        XCTAssertEqual(AnalyticsServerError.safeCode("NOT_AUTHORIZED"), "NOT_AUTHORIZED")
        XCTAssertEqual(AnalyticsServerError.safeCode("FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED"),
                       "FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED")
        XCTAssertEqual(AnalyticsServerError.safeCode("invalid_grant"), "invalid_grant")
        XCTAssertEqual(AnalyticsServerError.safeCode("ENTITY_ERROR.ATTRIBUTE-1"), "ENTITY_ERROR.ATTRIBUTE-1")

        XCTAssertNil(AnalyticsServerError.safeCode(nil))
        XCTAssertNil(AnalyticsServerError.safeCode(""))
        XCTAssertNil(AnalyticsServerError.safeCode("Authentication credentials are missing"), "Free text")
        XCTAssertNil(AnalyticsServerError.safeCode("user@example.com"))
        XCTAssertNil(AnalyticsServerError.safeCode("401"), "Digits only")
        XCTAssertNil(AnalyticsServerError.safeCode(String(repeating: "A", count: 61)), "Too long")
        XCTAssertEqual(AnalyticsServerError.safeCode(String(repeating: "A", count: 60))?.count, 60)
    }

    // MARK: - Machine code in bodies

    func testMachineCodeOfAppStoreConnectGoogleAndOAuthBodies() {
        let apple = #"{"errors":[{"status":"401","code":"NOT_AUTHORIZED","title":"Authentication credentials are missing or invalid.","detail":"Provide a properly configured and signed bearer token"}]}"#
        XCTAssertEqual(ServerErrorBody.machineCode(apple), "NOT_AUTHORIZED")
        XCTAssertEqual(ServerErrorBody.machineCode("validation failed (401): " + apple), "NOT_AUTHORIZED")
        XCTAssertEqual(ServerErrorBody.machineCode(#"[{"code":"FORBIDDEN_ERROR","detail":"x"}]"#), "FORBIDDEN_ERROR")

        let google = #"{"error":{"code":403,"message":"The caller does not have permission","status":"PERMISSION_DENIED"}}"#
        XCTAssertEqual(ServerErrorBody.machineCode(google), "PERMISSION_DENIED")

        let oauth = #"{"error":"invalid_grant","error_description":"Token has been expired or revoked."}"#
        XCTAssertEqual(ServerErrorBody.machineCode(oauth), "invalid_grant")
    }

    func testMachineCodeIgnoresTextAndUnsafeCodes() {
        XCTAssertNil(ServerErrorBody.machineCode("Service Unavailable"))
        XCTAssertNil(ServerErrorBody.machineCode("<html><body>oops</body></html>"))
        XCTAssertNil(ServerErrorBody.machineCode(#"{"errors":[{"code":"has spaces in it","detail":"x"}]}"#))
        XCTAssertNil(ServerErrorBody.machineCode(#"{"message":"Something"}"#))
    }

    // MARK: - Details per error

    func testAppleValidationRefusal() {
        let body = #"{"errors":[{"status":"401","code":"NOT_AUTHORIZED","detail":"secret detail"}]}"#
        let failure = AnalyticsFailure(error: StackError.Auth(message: "validation failed (401): \(body)"))

        XCTAssertEqual(failure.category, .invalidCredentials)
        XCTAssertEqual(failure.httpStatus, 401)
        XCTAssertEqual(failure.errorCode, "NOT_AUTHORIZED")
        XCTAssertNil(failure.errorType)
        XCTAssertFalse(failure.parameters.values.contains { $0.stringValue.contains("secret") })
    }

    func testStackErrorHttpAndPendingAgreements() {
        let http = AnalyticsFailure(error: StackError.Http(status: 503, message: #"{"errors":[{"code":"UNEXPECTED_ERROR"}]}"#))
        XCTAssertEqual(http.category, .server)
        XCTAssertEqual(http.httpStatus, 503)
        XCTAssertEqual(http.errorCode, "UNEXPECTED_ERROR")

        let agreements = AnalyticsFailure(error: StackError.PendingAgreements(message: "App Store Connect has pending agreements"))
        XCTAssertEqual(agreements.category, .forbidden)
        XCTAssertEqual(agreements.httpStatus, 403)
        XCTAssertNil(agreements.errorCode)
    }

    func testGooglePlayAndOAuthAuthMessages() {
        let play = AnalyticsFailure(error: StackError.Auth(message: "Google did not accept the service account's authorization (HTTP 401): the access token may be invalid. Google said: x"))
        XCTAssertEqual(play.httpStatus, 401)
        XCTAssertNil(play.errorCode)

        let oauth = AnalyticsFailure(error: StackError.Auth(message: "Google OAuth token exchange failed (invalid_grant): Invalid JWT Signature."))
        XCTAssertNil(oauth.httpStatus)
        XCTAssertEqual(oauth.errorCode, "invalid_grant")

        let plain = AnalyticsFailure(error: StackError.Auth(message: "the host's access token provider failed: x"))
        XCTAssertNil(plain.httpStatus)
        XCTAssertNil(plain.errorCode)
    }

    func testFirebaseAndGoogleSignInErrors() throws {
        let json = #"{"error":{"code":403,"message":"denied","status":"PERMISSION_DENIED"}}"#
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(json.utf8))
        let firebase = AnalyticsFailure(error: APIProviderFirebase.Error.requestFailure(403, response, nil))
        XCTAssertEqual(firebase.httpStatus, 403)
        XCTAssertEqual(firebase.errorCode, "PERMISSION_DENIED")

        let token = AnalyticsFailure(error: FirebaseAuthError.tokenExchangeFailed(statusCode: 400, body: #"{"error":"invalid_grant","error_description":"x"}"#))
        XCTAssertEqual(token.category, .invalidCredentials)
        XCTAssertEqual(token.httpStatus, 400)
        XCTAssertEqual(token.errorCode, "invalid_grant")

        let google = AnalyticsFailure(error: GoogleAuthError.http(statusCode: 403, summary: GoogleAPIErrorSummary(status: "PERMISSION_DENIED")))
        XCTAssertEqual(google.httpStatus, 403)
        XCTAssertEqual(google.errorCode, "PERMISSION_DENIED")

        let oauth = AnalyticsFailure(error: GoogleAuthError.http(statusCode: 400, summary: GoogleAPIErrorSummary(oauthError: "invalid_client")))
        XCTAssertEqual(oauth.errorCode, "invalid_client")
    }

    // MARK: - Error type

    func testErrorTypeOnlyForUnknownAndNetwork() {
        XCTAssertEqual(AnalyticsFailure(error: URLError(.notConnectedToInternet)).errorType, "URLError.-1009")
        XCTAssertEqual(AnalyticsFailure(error: StackError.Unsupported(message: "secret")).errorType, "StackError.Unsupported")
        XCTAssertEqual(AnalyticsFailure(error: StackError.Network(message: "host x")).errorType, "StackError.Network")
        XCTAssertNil(AnalyticsFailure(error: StackError.Auth(message: "x")).errorType, "Classified: no type")
        XCTAssertNil(AnalyticsFailure(error: GooglePlayServiceAccount.ParseError.malformedJSON).errorType)
    }

    func testErrorTypeDescriptors() {
        let decoding = DecodingError.keyNotFound(TestKey(), .init(codingPath: [], debugDescription: "secret"))
        XCTAssertEqual(AnalyticsErrorType.describe(decoding), "DecodingError.keyNotFound")
        XCTAssertEqual(AnalyticsErrorType.describe(GoogleAuthError.network(.timedOut)), "URLError.-1001")
        XCTAssertEqual(AnalyticsErrorType.describe(GoogleAuthError.noRefreshToken), "GoogleAuthError.noRefreshToken")
        XCTAssertEqual(AnalyticsErrorType.describe(NSError(domain: NSCocoaErrorDomain, code: 4)), "NSError.NSCocoaErrorDomain.4")
        XCTAssertEqual(AnalyticsErrorType.describe(NSError(domain: "com.example.private", code: 12, userInfo: [NSLocalizedDescriptionKey: "secret"])),
                       "NSError.other.12")
        XCTAssertEqual(AnalyticsErrorType.describe(APIProviderFirebase.Error.requestExecutorError(URLError(.cannotFindHost))),
                       "APIProviderFirebase.requestExecutorError.URLError.-1003")
        XCTAssertEqual(AnalyticsErrorType.describe(AccountWizardError(message: "secret")), "AccountWizardError")
    }

    func testErrorTypeNeverCarriesAssociatedText() {
        let described = AnalyticsErrorType.describe(StackError.Decode(message: "secret payload"))
        XCTAssertFalse(described.contains("secret"))
        XCTAssertLessThanOrEqual(described.count, AnalyticsErrorType.maxLength)
    }

    // MARK: - Parameters

    func testParametersCarryEveryKnownDetail() {
        let failure = AnalyticsFailure(category: .validation, field: .keyId, httpStatus: 401, errorCode: "NOT_AUTHORIZED", errorType: "URLError.-1009")

        XCTAssertEqual(failure.parameters, [
            AnalyticsParameterKey.errorCategory: .string("validation"),
            AnalyticsParameterKey.errorField: .string("key_id"),
            AnalyticsParameterKey.httpStatus: .int(401),
            AnalyticsParameterKey.errorCode: .string("NOT_AUTHORIZED"),
            AnalyticsParameterKey.errorType: .string("URLError.-1009")
        ])
        XCTAssertEqual(AnalyticsFailure.validation.parameters, [AnalyticsParameterKey.errorCategory: .string("validation")])
    }

    private struct TestKey: CodingKey {
        var stringValue = "secret_key"
        var intValue: Int? = nil
        init() {}
        init?(stringValue: String) { nil }
        init?(intValue: Int) { nil }
    }
}
