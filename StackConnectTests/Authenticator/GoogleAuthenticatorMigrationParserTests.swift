import XCTest
@testable import StackConnect

/// Builds `MigrationPayload` protobufs by hand, the way Google Authenticator
/// encodes them.
enum MigrationPayloadFixture {

    struct Entry {
        var secret: Data = Data("12345678901234567890".utf8)
        var name = "alice@example.com"
        var issuer = ""
        var algorithm: UInt64 = 1
        var digits: UInt64 = 1
        var type: UInt64 = 2
        var counter: UInt64?
    }

    static func payload(
        _ entries: [Entry],
        version: UInt64 = 1,
        batchSize: Int = 1,
        batchIndex: Int = 0,
        batchId: Int = 0,
        extraField: Bool = false
    ) -> Data {
        var data = Data()
        for entry in entries {
            var message = Data()
            message += bytesField(1, entry.secret)
            if !entry.name.isEmpty { message += bytesField(2, Data(entry.name.utf8)) }
            if !entry.issuer.isEmpty { message += bytesField(3, Data(entry.issuer.utf8)) }
            message += varintField(4, entry.algorithm)
            message += varintField(5, entry.digits)
            message += varintField(6, entry.type)
            if let counter = entry.counter { message += varintField(7, counter) }
            data += bytesField(1, message)
        }
        data += varintField(2, version)
        data += varintField(3, UInt64(bitPattern: Int64(batchSize)))
        data += varintField(4, UInt64(bitPattern: Int64(batchIndex)))
        data += varintField(5, UInt64(bitPattern: Int64(batchId)))
        if extraField {
            // An unknown fixed32 field (number 9) and an unknown string (10).
            data += Data([0x4D, 1, 2, 3, 4])
            data += bytesField(10, Data("future".utf8))
        }
        return data
    }

    static func link(_ payload: Data, urlEncoded: Bool = true) -> String {
        let base64 = payload.base64EncodedString()
        let value = urlEncoded
            ? base64.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? base64
            : base64
        return "otpauth-migration://offline?data=\(value)"
    }

    static func varint(_ value: UInt64) -> Data {
        var value = value
        var data = Data()
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            data.append(byte)
        } while value != 0
        return data
    }

    static func varintField(_ number: UInt64, _ value: UInt64) -> Data {
        varint(number << 3) + varint(value)
    }

    static func bytesField(_ number: UInt64, _ bytes: Data) -> Data {
        varint(number << 3 | 2) + varint(UInt64(bytes.count)) + bytes
    }
}

final class GoogleAuthenticatorMigrationParserTests: XCTestCase {

    private typealias Fixture = MigrationPayloadFixture

    // MARK: - Public sample

    /// The sample export of the `dim13/otpauth` decoder project: one TOTP
    /// for "Example:alice@google.com", secret "Hello!\u{DE}\u{AD}\u{BE}\u{EF}"
    /// (Base32 JBSWY3DPEHPK3PXP). Bytes checked by hand.
    func testDecodesThePublicSamplePayload() throws {
        let link = "otpauth-migration://offline?data=CjEKCkhlbGxvId6tvu8SGEV4YW1wbGU6YWxpY2VAZ29vZ2xlLmNvbRoHRXhhbXBsZSABKAEwAhABGAEgACgA"

        let batch = try GoogleAuthenticatorMigrationParser.parse(link)

        XCTAssertEqual(batch.result.drafts.count, 1)
        XCTAssertTrue(batch.result.skipped.isEmpty)
        let draft = try XCTUnwrap(batch.result.drafts.first)
        XCTAssertEqual(draft.issuer, "Example")
        XCTAssertEqual(draft.accountName, "alice@google.com")
        XCTAssertEqual(draft.secret, try Base32.decode("JBSWY3DPEHPK3PXP"))
        XCTAssertEqual(draft.algorithm, .sha1)
        XCTAssertEqual(draft.digits, 6)
        XCTAssertEqual(draft.period, 30)
        XCTAssertEqual(batch.batchSize, 1)
        XCTAssertEqual(batch.batchIndex, 0)
        XCTAssertEqual(batch.batchId, 0)
    }

    // MARK: - Hand-built payloads

    func testDecodesSeveralEntriesWithTheirSettings() throws {
        let payload = Fixture.payload([
            .init(secret: Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), name: "GitHub:dana", issuer: "GitHub"),
            .init(name: "ops@example.com", issuer: "AWS", algorithm: 2, digits: 2),
            .init(name: "Vault", algorithm: 3)
        ])

        let batch = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload))

        XCTAssertEqual(batch.result.drafts.map(\.issuer), ["GitHub", "AWS", ""])
        XCTAssertEqual(batch.result.drafts.map(\.accountName), ["dana", "ops@example.com", "Vault"])
        XCTAssertEqual(batch.result.drafts.map(\.algorithm), [.sha1, .sha256, .sha512])
        XCTAssertEqual(batch.result.drafts.map(\.digits), [6, 8, 6])
        XCTAssertEqual(batch.result.drafts.first?.secret, Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), "The secret is raw bytes, not Base32")
    }

    func testIssuerFieldWinsOverTheNamePrefix() throws {
        let payload = Fixture.payload([.init(name: "Old Name:dana", issuer: "New Name")])

        let draft = try XCTUnwrap(GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload)).result.drafts.first)

        XCTAssertEqual(draft.issuer, "New Name")
        XCTAssertEqual(draft.accountName, "dana")
    }

    func testIssuerFallsBackToTheNamePrefix() throws {
        let payload = Fixture.payload([.init(name: "Dropbox: dana@example.com", issuer: "")])

        let draft = try XCTUnwrap(GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload)).result.drafts.first)

        XCTAssertEqual(draft.issuer, "Dropbox")
        XCTAssertEqual(draft.accountName, "dana@example.com")
    }

    func testUnspecifiedAlgorithmDigitsAndTypeUseTheDefaults() throws {
        let payload = Fixture.payload([.init(name: "Slack:dana", algorithm: 0, digits: 0, type: 0)])

        let draft = try XCTUnwrap(GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload)).result.drafts.first)

        XCTAssertEqual(draft.algorithm, .sha1)
        XCTAssertEqual(draft.digits, 6)
    }

    func testHOTPAndMD5EntriesAreSkippedWithTheirReason() throws {
        let payload = Fixture.payload([
            .init(name: "Counter:dana", type: 1, counter: 4),
            .init(name: "dana", issuer: "Legacy", algorithm: 4),
            .init(name: "GitLab:dana")
        ])

        let result = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload)).result

        XCTAssertEqual(result.drafts.map(\.issuer), ["GitLab"])
        XCTAssertEqual(result.skipped, [
            AuthenticatorImportSkip(title: "Counter", reason: .counterBased),
            AuthenticatorImportSkip(title: "Legacy", reason: .unsupportedAlgorithm("MD5"))
        ])
        XCTAssertFalse(result.skipped[1].message.isEmpty)
    }

    func testEntryWithoutSecretIsSkipped() throws {
        let payload = Fixture.payload([.init(secret: Data(), name: "Empty:dana")])

        let result = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload)).result

        XCTAssertTrue(result.drafts.isEmpty)
        XCTAssertEqual(result.skipped.first?.reason, .missingSecret)
    }

    func testReadsBatchInfoIncludingANegativeBatchId() throws {
        let payload = Fixture.payload([.init()], batchSize: 3, batchIndex: 2, batchId: -1_368_473_617)

        let batch = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload))

        XCTAssertEqual(batch.batchSize, 3)
        XCTAssertEqual(batch.batchIndex, 2)
        XCTAssertEqual(batch.batchId, -1_368_473_617)
    }

    func testUnknownFieldsAreSkipped() throws {
        let payload = Fixture.payload([.init(name: "Figma:dana")], extraField: true)

        let batch = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload))

        XCTAssertEqual(batch.result.drafts.map(\.issuer), ["Figma"])
    }

    // MARK: - Link encodings

    func testAcceptsUnencodedBase64WithPadding() throws {
        // 3 entries of different sizes give a payload with `+`, `/` or `=`.
        let payload = Fixture.payload([.init(secret: Data(repeating: 0xFB, count: 11), name: "A:b")])
        let base64 = payload.base64EncodedString()
        XCTAssertTrue(base64.contains("+") || base64.contains("/") || base64.hasSuffix("="), "Fixture exercises the special characters: \(base64)")

        let raw = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload, urlEncoded: false))
        let encoded = try GoogleAuthenticatorMigrationParser.parse(Fixture.link(payload, urlEncoded: true))

        XCTAssertEqual(raw, encoded)
        XCTAssertEqual(raw.result.drafts.first?.secret, Data(repeating: 0xFB, count: 11))
    }

    func testAcceptsBase64WithoutPaddingAndURLSafeAlphabet() throws {
        let payload = Fixture.payload([.init(secret: Data(repeating: 0xFB, count: 11), name: "A:b")])
        let urlSafe = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        let batch = try GoogleAuthenticatorMigrationParser.parse("otpauth-migration://offline?data=\(urlSafe)")

        XCTAssertEqual(batch.result.drafts.first?.secret, Data(repeating: 0xFB, count: 11))
    }

    func testRestoresAPlusTurnedIntoASpace() throws {
        let payload = Fixture.payload([.init(secret: Data(repeating: 0xFB, count: 11), name: "A:b")])
        let base64 = payload.base64EncodedString()
        try XCTSkipUnless(base64.contains("+"), "Fixture has no '+'")

        let batch = try GoogleAuthenticatorMigrationParser.parse("otpauth-migration://offline?data=\(base64.replacingOccurrences(of: "+", with: " "))")

        XCTAssertEqual(batch.result.drafts.first?.secret, Data(repeating: 0xFB, count: 11))
    }

    func testDetectsMigrationLinks() {
        XCTAssertTrue(GoogleAuthenticatorMigrationParser.isMigrationURI(" OTPAUTH-MIGRATION://offline?data=x"))
        XCTAssertFalse(GoogleAuthenticatorMigrationParser.isMigrationURI("otpauth://totp/A?secret=JBSWY3DPEHPK3PXP"))
    }

    // MARK: - Malformed

    func testMalformedLinksThrow() {
        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.parse("otpauth://totp/A?secret=JBSWY3DPEHPK3PXP")) {
            XCTAssertEqual($0 as? GoogleAuthenticatorMigrationParser.ParseError, .notMigration)
        }
        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.parse("otpauth-migration://offline")) {
            XCTAssertEqual($0 as? GoogleAuthenticatorMigrationParser.ParseError, .missingData)
        }
        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.parse("otpauth-migration://offline?data=")) {
            XCTAssertEqual($0 as? GoogleAuthenticatorMigrationParser.ParseError, .missingData)
        }
        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.parse("otpauth-migration://offline?data=%%%%")) {
            XCTAssertEqual($0 as? GoogleAuthenticatorMigrationParser.ParseError, .invalidBase64)
        }
    }

    func testTruncatedPayloadThrows() {
        let payload = Fixture.payload([.init(name: "GitHub:dana")])
        let truncated = payload.prefix(payload.count / 2)

        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.decodePayload(Data(truncated))) {
            XCTAssertEqual($0 as? GoogleAuthenticatorMigrationParser.ParseError, .malformedPayload)
        }
    }

    func testWrongWireTypeOrGroupThrows() {
        // Field 1 (otp_parameters) as a varint, and a start-group wire type.
        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.decodePayload(Data([0x08, 0x01])))
        XCTAssertThrowsError(try GoogleAuthenticatorMigrationParser.decodePayload(Data([0x0B])))
        XCTAssertFalse(GoogleAuthenticatorMigrationParser.message(for: GoogleAuthenticatorMigrationParser.ParseError.malformedPayload).isEmpty)
    }

    func testProtobufReaderReadsMultiByteVarints() throws {
        var reader = ProtobufReader(MigrationPayloadFixture.varint(300))
        XCTAssertEqual(try reader.readVarint(), 300)
        XCTAssertTrue(reader.isAtEnd)

        var overlong = ProtobufReader(Data(repeating: 0xFF, count: 11))
        XCTAssertThrowsError(try overlong.readVarint()) {
            XCTAssertEqual($0 as? ProtobufReader.ReadError, .malformedVarint)
        }
    }
}
