import XCTest
@testable import StackConnect

final class BitwardenExportParserTests: XCTestCase {

    private let secretText = "IIO5SCP3766LMSAB5HJCQPNDCCNAZ532"

    private func parse(_ text: String) throws -> AuthenticatorImportResult {
        try BitwardenExportParser.parse(Data(text.utf8))
    }

    // MARK: - Bitwarden Authenticator

    func testAuthenticatorJSON() throws {
        let json = """
        {
          "encrypted": false,
          "items": [
            {
              "favorite": false,
              "id": "52A4DFB0-F19E-4C9D-82A1-BBEE95BBEF81",
              "login": {
                "totp": "otpauth://totp/Amazon:alice@bitwarden.com?secret=\(secretText)&issuer=Amazon&algorithm=SHA256&digits=8&period=60",
                "username": "alice@bitwarden.com"
              },
              "name": "Amazon",
              "type": 1
            },
            {
              "favorite": true,
              "id": "B1D7F0B4-1F0F-4B3A-9E9E-2D0B5F2E4E10",
              "login": { "totp": "otpauth://totp/alice?secret=\(secretText)" },
              "name": "Unlabelled",
              "type": 1
            }
          ]
        }
        """

        let result = try parse(json)

        XCTAssertEqual(result.drafts.count, 2)
        XCTAssertTrue(result.skipped.isEmpty)
        let amazon = result.drafts[0]
        XCTAssertEqual(amazon.issuer, "Amazon")
        XCTAssertEqual(amazon.accountName, "alice@bitwarden.com")
        XCTAssertEqual(amazon.secret, try Base32.decode(secretText))
        XCTAssertEqual(amazon.algorithm, .sha256)
        XCTAssertEqual(amazon.digits, 8)
        XCTAssertEqual(amazon.period, 60)
        XCTAssertEqual(result.drafts[1].issuer, "Unlabelled", "A URI without issuer takes the item name")
    }

    func testAuthenticatorCSV() throws {
        let csv = """
        folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp
        ,,login,Amazon,,,0,,alice@bitwarden.com,,otpauth://totp/Amazon:alice@bitwarden.com?secret=\(secretText)&issuer=Amazon
        ,,login,GitHub,,,0,,dana,,otpauth://totp/GitHub:dana?secret=JBSWY3DPEHPK3PXP&issuer=GitHub

        """

        let result = try parse(csv)

        XCTAssertEqual(result.drafts.map(\.issuer), ["Amazon", "GitHub"])
        XCTAssertEqual(result.drafts.map(\.accountName), ["alice@bitwarden.com", "dana"])
    }

    // MARK: - Password manager

    func testPasswordManagerJSONWithBareSecretAndURI() throws {
        let json = """
        {
          "encrypted": false,
          "folders": [],
          "items": [
            { "id": "1", "type": 1, "name": "Northwind VPN",
              "login": { "username": "dana@northwind.example", "password": "hunter2", "totp": "jbsw y3dp ehpk 3pxp", "uris": [] } },
            { "id": "2", "type": 1, "name": "Figma",
              "login": { "username": "dana", "totp": "otpauth://totp/Figma:dana?secret=JBSWY3DPEHPK3PXP&issuer=Figma" } },
            { "id": "3", "type": 1, "name": "No 2FA", "login": { "username": "dana", "password": "x", "totp": null } },
            { "id": "4", "type": 2, "name": "A secure note", "secureNote": { "type": 0 } },
            { "id": "5", "type": 1, "name": "Empty", "login": { "totp": "" } }
          ]
        }
        """

        let result = try parse(json)

        XCTAssertEqual(result.drafts.count, 2, "Items without a TOTP are ignored")
        XCTAssertTrue(result.skipped.isEmpty)
        let vpn = result.drafts[0]
        XCTAssertEqual(vpn.issuer, "Northwind VPN", "A bare secret takes the item name as issuer")
        XCTAssertEqual(vpn.accountName, "dana@northwind.example", "…and the username as account")
        XCTAssertEqual(vpn.secret, try Base32.decode("JBSWY3DPEHPK3PXP"))
        XCTAssertEqual(vpn.algorithm, .sha1)
        XCTAssertEqual(vpn.digits, 6)
        XCTAssertEqual(result.drafts[1].issuer, "Figma")
    }

    func testPasswordManagerCSVWithQuotedCommasAndNewlines() throws {
        let csv = "\u{FEFF}folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\r\n"
            + "Work,1,login,\"Acme, Inc.\",\"line one\nline two, with comma\",,0,https://acme.example,\"dana \"\"the admin\"\"\",\"p,w\",JBSWY3DPEHPK3PXP\r\n"
            + ",,login,No code,,,0,,dana,secret,\r\n"
            + ",,note,A note,\"multi\nline\",,0,,,,\r\n"

        let result = try parse(csv)

        XCTAssertEqual(result.drafts.count, 1)
        XCTAssertEqual(result.drafts.first?.issuer, "Acme, Inc.")
        XCTAssertEqual(result.drafts.first?.accountName, "dana \"the admin\"")
        XCTAssertTrue(result.skipped.isEmpty)
    }

    // MARK: - Skipped and refused

    func testSteamAndInvalidEntriesAreSkippedWithReasons() throws {
        let json = """
        { "encrypted": false, "items": [
          { "name": "Steam", "login": { "totp": "steam://ABCDEFGHIJKLMNOP" } },
          { "name": "Counter", "login": { "totp": "otpauth://hotp/Counter:dana?secret=JBSWY3DPEHPK3PXP&counter=1" } },
          { "name": "MD5 thing", "login": { "totp": "otpauth://totp/X:dana?secret=JBSWY3DPEHPK3PXP&algorithm=MD5" } },
          { "name": "Garbage", "login": { "totp": "not a secret!" } },
          { "name": "", "login": { "username": "lonely", "totp": "otpauth://totp/x?issuer=x" } },
          { "name": "Other scheme", "login": { "totp": "https://example.com" } },
          { "name": "Fine", "login": { "totp": "JBSWY3DPEHPK3PXP" } }
        ] }
        """

        let result = try parse(json)

        XCTAssertEqual(result.drafts.map(\.issuer), ["Fine"])
        XCTAssertEqual(result.skipped, [
            AuthenticatorImportSkip(title: "Steam", reason: .steam),
            AuthenticatorImportSkip(title: "Counter", reason: .counterBased),
            AuthenticatorImportSkip(title: "MD5 thing", reason: .unsupportedAlgorithm("MD5")),
            AuthenticatorImportSkip(title: "Garbage", reason: .invalidSecret),
            AuthenticatorImportSkip(title: "lonely", reason: .missingSecret),
            AuthenticatorImportSkip(title: "Other scheme", reason: .unreadable)
        ])
        XCTAssertTrue(result.skipped.allSatisfy { !$0.message.isEmpty })
    }

    func testEncryptedExportsAreRefused() {
        let accountRestricted = """
        { "encrypted": true, "encKeyValidation_DO_NOT_EDIT": "2.abc|def|ghi", "folders": [], "items": [] }
        """
        let passwordProtected = """
        { "encrypted": true, "passwordProtected": true, "salt": "c2FsdA==", "kdfType": 0, "kdfIterations": 600000, "data": "2.abc|def|ghi" }
        """

        for json in [accountRestricted, passwordProtected] {
            XCTAssertThrowsError(try parse(json)) {
                XCTAssertEqual($0 as? BitwardenExportParser.ParseError, .encrypted)
            }
        }
        XCTAssertTrue(BitwardenExportParser.message(for: BitwardenExportParser.ParseError.encrypted).contains("unencrypted"))
    }

    func testOtherFilesAreRefused() {
        for text in ["name,email\nDana,dana@example.com", "{\"accounts\": []}", "{ not json", ""] {
            XCTAssertThrowsError(try parse(text), text) {
                XCTAssertEqual($0 as? BitwardenExportParser.ParseError, .unrecognized)
            }
        }
        XCTAssertThrowsError(try BitwardenExportParser.parse(Data([0xFF, 0xFE, 0xFD])))
    }

    // MARK: - CSV parser

    func testCSVParserHandlesQuotesAndLineEndings() {
        let rows = CSVParser.rows(in: "a,\"b,c\",\"d\"\"e\"\r\n\"multi\nline\",,x\n\nlast")

        XCTAssertEqual(rows, [
            ["a", "b,c", "d\"e"],
            ["multi\nline", "", "x"],
            ["last"]
        ])
    }
}
