import XCTest
import CryptoKit
@testable import StackConnect

/// The offline format checks of the App Store Connect API key form. Valid
/// `.p8` cases use a throwaway P-256 key generated per test.
final class AppStoreConnectKeyFormatTests: XCTestCase {

    private let issuerID = "69a6de7f-1234-47e3-e053-5b8c7c11a4d1"
    private let keyID = "ABC1234567"

    /// A real PKCS#8 PEM, as App Store Connect downloads it.
    private func makeP8() -> String {
        P256.Signing.PrivateKey().pemRepresentation
    }

    private func body(of pem: String) -> String {
        pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
    }

    // MARK: - IDs

    func testUUIDIsCaseInsensitive() {
        XCTAssertTrue(AppStoreConnectKeyFormat.isUUID(issuerID))
        XCTAssertTrue(AppStoreConnectKeyFormat.isUUID(issuerID.uppercased()))
        XCTAssertFalse(AppStoreConnectKeyFormat.isUUID("69a6de7f-1234-47e3-e053"))
        XCTAssertFalse(AppStoreConnectKeyFormat.isUUID(keyID))
    }

    func testKeyIDIsUppercaseLettersAndDigits() {
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidKeyID("ABC1234567"))
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidKeyID("2X9R4HXF34"))
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidKeyID("abc1234567"), "Lowercase")
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidKeyID("ABC-234567"))
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidKeyID("ÄBC1234567"))
    }

    func testIDsAreTrimmedOfWhitespaceNewlinesAndInvisibleCharacters() {
        XCTAssertEqual(AppStoreConnectKeyFormat.normalizedID(" \tABC1234567\r\n"), "ABC1234567")
        XCTAssertEqual(AppStoreConnectKeyFormat.normalizedID("\u{200B}ABC1234567\u{FEFF}"), "ABC1234567")
        XCTAssertEqual(AppStoreConnectKeyFormat.normalizedID("ABC12\u{200D}34567\u{00A0}"), "ABC1234567")
    }

    // MARK: - Key ID length (bug: a 12-character individual Key ID was refused)

    func testTwelveCharacterIndividualKeyIDIsValid_bugIndividualKeyIDRejected() {
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidKeyID("QWER12TYUI34"))
        XCTAssertNil(AppStoreConnectKeyFormat.issue(keyType: .individual, issuerID: "", keyID: "QWER12TYUI34", privateKey: makeP8()))
    }

    func testKeyIDLengthsFrom8To20AreValid_bugIndividualKeyIDRejected() {
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidKeyID("ABCD1234"))
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidKeyID("ABC1234567"))
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidKeyID(String(repeating: "A1", count: 10)))
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidKeyID("ABC1234"), "7 characters")
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidKeyID(String(repeating: "A1", count: 10) + "B"), "21 characters")
    }

    func testTwelveCharacterKeyIDIsReadFromTheFileName_bugIndividualKeyIDRejected() {
        XCTAssertEqual(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_QWER12TYUI34.p8"), "QWER12TYUI34")
        XCTAssertEqual(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_QWER12TYUI34 (1).p8"), "QWER12TYUI34")
        XCTAssertNil(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_ABC1234.p8"), "7 characters")
    }

    // MARK: - .p8

    func testFullPEMIsAValidKey() {
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidPrivateKey(makeP8()))
    }

    func testBareBase64BodyIsAValidKey() {
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidPrivateKey(body(of: makeP8())))
    }

    func testCRLFAndInvisibleCharactersAreTolerated() {
        let pem = makeP8()
        let crlf = pem.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidPrivateKey(crlf))

        let sprinkled = "\u{FEFF}" + pem.replacingOccurrences(of: "\n", with: "\n\u{200B} ")
        XCTAssertTrue(AppStoreConnectKeyFormat.isValidPrivateKey(sprinkled))
    }

    func testNormalizedBodyIsTheBase64Only() {
        let pem = makeP8()
        let normalized = AppStoreConnectKeyFormat.normalizedPrivateKeyBody("  " + pem.replacingOccurrences(of: "\n", with: "\r\n") + "\n")
        XCTAssertEqual(normalized, body(of: pem))
        XCTAssertFalse(normalized.contains("-"))
        XCTAssertFalse(normalized.contains("\r"))
    }

    func testGarbageIsNotAValidKey() {
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidPrivateKey(""))
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidPrivateKey("pk"))
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidPrivateKey("-----BEGIN PRIVATE KEY-----\nnot base64 at all!\n-----END PRIVATE KEY-----"))
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidPrivateKey(Data(repeating: 7, count: 138).base64EncodedString()),
                       "Valid base64 that isn't a key")
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidPrivateKey(GooglePlayTestFixtures.serviceAccountJSON()),
                       "A service account JSON")
    }

    func testAKeyOfAnotherCurveIsRejected() {
        XCTAssertFalse(AppStoreConnectKeyFormat.isValidPrivateKey(P384.Signing.PrivateKey().pemRepresentation))
    }

    // MARK: - Form

    func testATeamKeyPasses() {
        XCTAssertNil(AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: issuerID, keyID: keyID, privateKey: makeP8()))
    }

    func testAnIndividualKeyWithoutIssuerIDPasses() {
        XCTAssertNil(AppStoreConnectKeyFormat.issue(keyType: .individual, issuerID: "", keyID: keyID, privateKey: makeP8()))
        XCTAssertNil(AppStoreConnectKeyFormat.issue(keyType: .individual, issuerID: " \n\u{200B}", keyID: keyID, privateKey: makeP8()))
    }

    func testPaddedIDsPass() {
        XCTAssertNil(AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: "\(issuerID.uppercased())\n", keyID: " \(keyID)\u{200B}", privateKey: makeP8()))
    }

    func testAnIssuerIDThatIsNotAUUIDNamesTheIssuerID() {
        let issue = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: "my-team", keyID: keyID, privateKey: makeP8())
        XCTAssertEqual(issue?.field, .issuerID)
        XCTAssertEqual(issue?.message, AppStoreConnectKeyFormat.Copy.invalidIssuerID)
    }

    func testAnIssuerIDShapedLikeAKeyIDIsSwapped() {
        let issue = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: keyID, keyID: "", privateKey: makeP8())
        XCTAssertEqual(issue?.field, .swappedIDs)
        XCTAssertEqual(issue?.message, AppStoreConnectKeyFormat.Copy.swappedIDs)
    }

    func testAKeyIDShapedLikeAUUIDIsSwapped() {
        XCTAssertEqual(AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: keyID, keyID: issuerID, privateKey: makeP8())?.field, .swappedIDs)
        XCTAssertEqual(AppStoreConnectKeyFormat.issue(keyType: .individual, issuerID: "", keyID: issuerID, privateKey: makeP8())?.field, .keyID)
    }

    func testAnInvalidKeyIDNamesTheKeyID() {
        let lowercase = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: issuerID, keyID: "abc1234567", privateKey: makeP8())
        XCTAssertEqual(lowercase?.field, .keyID)
        XCTAssertEqual(lowercase?.message, AppStoreConnectKeyFormat.Copy.invalidKeyID)

        let missing = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: issuerID, keyID: "  ", privateKey: makeP8())
        XCTAssertEqual(missing?.field, .keyID)
        XCTAssertEqual(missing?.message, AppStoreConnectKeyFormat.Copy.missingKeyID)
    }

    func testAnInvalidKeyNamesThePrivateKey() {
        let garbage = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: issuerID, keyID: keyID, privateKey: "pk")
        XCTAssertEqual(garbage?.field, .privateKey)
        XCTAssertEqual(garbage?.message, AppStoreConnectKeyFormat.Copy.invalidPrivateKey)

        let missing = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: issuerID, keyID: keyID, privateKey: "\n-----BEGIN PRIVATE KEY-----\n-----END PRIVATE KEY-----\n")
        XCTAssertEqual(missing?.field, .privateKey)
        XCTAssertEqual(missing?.message, AppStoreConnectKeyFormat.Copy.missingPrivateKey)
    }

    func testATeamKeyNeedsItsIssuerID() {
        let issue = AppStoreConnectKeyFormat.issue(keyType: .team, issuerID: " ", keyID: keyID, privateKey: makeP8())
        XCTAssertEqual(issue?.field, .issuerID)
        XCTAssertEqual(issue?.message, AppStoreConnectKeyFormat.Copy.missingIssuerID)
    }

    func testAnIndividualKeyIgnoresTheIssuerIDField() {
        XCTAssertNil(AppStoreConnectKeyFormat.issue(keyType: .individual, issuerID: "anything", keyID: keyID, privateKey: makeP8()))
        let uuidAsKeyID = AppStoreConnectKeyFormat.issue(keyType: .individual, issuerID: "", keyID: issuerID, privateKey: makeP8())
        XCTAssertEqual(uuidAsKeyID?.message, AppStoreConnectKeyFormat.Copy.issuerIDInKeyID)
    }

    func testIssueRawValuesAreTheAnalyticsValues() {
        XCTAssertEqual(AppStoreConnectKeyField.allCases.map(\.rawValue), ["issuer_id", "key_id", "private_key", "swapped_ids"])
        XCTAssertEqual(AppStoreConnectKeyField.allCases.map { AnalyticsErrorField($0).rawValue },
                       AppStoreConnectKeyField.allCases.map(\.rawValue))
    }

    // MARK: - File name

    func testKeyIDIsReadFromTheDownloadedFileName() {
        XCTAssertEqual(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_ABC1234567.p8"), "ABC1234567")
        XCTAssertEqual(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_ABC1234567 (1).p8"), "ABC1234567")
        XCTAssertEqual(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_ABC1234567-2.p8"), "ABC1234567")
        XCTAssertEqual(AppStoreConnectKeyFormat.keyID(fromFileName: "authkey_ABC1234567.P8"), "ABC1234567")
    }

    func testOtherFileNamesHaveNoKeyID() {
        XCTAssertNil(AppStoreConnectKeyFormat.keyID(fromFileName: "key.p8"))
        XCTAssertNil(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_ABC123.p8"), "Too short")
        XCTAssertNil(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_abc1234567.p8"), "Lowercase Key ID")
        XCTAssertNil(AppStoreConnectKeyFormat.keyID(fromFileName: "AuthKey_ABC1234567.json"))
        XCTAssertNil(AppStoreConnectKeyFormat.keyID(fromFileName: "MyAuthKey_ABC1234567.p8"))
    }

    // MARK: - Credentials

    func testCoreAccountIdIsTheKeyIDForAnIndividualKey() {
        let team = AppleCredentials(issuerID: issuerID, privateKeyID: keyID, privateKey: "k")
        let individual = AppleCredentials(issuerID: "", privateKeyID: keyID, privateKey: "k")

        XCTAssertFalse(team.isIndividualKey)
        XCTAssertEqual(team.apiKeyCoreAccountId, issuerID)
        XCTAssertTrue(individual.isIndividualKey)
        XCTAssertEqual(individual.apiKeyCoreAccountId, keyID)
        XCTAssertFalse(AppleCredentials(webSession: AppleWebSessionReference(appleId: "a@b.c", teamId: 1, teamName: "T")).isIndividualKey)
    }
}
