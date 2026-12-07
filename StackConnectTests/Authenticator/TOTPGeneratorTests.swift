import XCTest
@testable import StackConnect

/// RFC 6238 Appendix B test vectors (8 digits, 30 s) and RFC 4226 Appendix D.
final class TOTPGeneratorTests: XCTestCase {

    private let sha1Seed = Data("12345678901234567890".utf8)
    private let sha256Seed = Data("12345678901234567890123456789012".utf8)
    private let sha512Seed = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)

    /// (Unix time, SHA1, SHA256, SHA512)
    private let vectors: [(TimeInterval, String, String, String)] = [
        (59, "94287082", "46119246", "90693936"),
        (1_111_111_109, "07081804", "68084774", "25091201"),
        (1_111_111_111, "14050471", "67062674", "99943326"),
        (1_234_567_890, "89005924", "91819424", "93441116"),
        (2_000_000_000, "69279037", "90698825", "38618901"),
        (20_000_000_000, "65353130", "77737706", "47863826")
    ]

    func testRFC6238SHA1Vectors() {
        for (time, expected, _, _) in vectors {
            let code = TOTPGenerator.code(secret: sha1Seed, at: Date(timeIntervalSince1970: time), algorithm: .sha1, digits: 8)
            XCTAssertEqual(code, expected, "SHA1 at \(time)")
        }
    }

    func testRFC6238SHA256Vectors() {
        for (time, _, expected, _) in vectors {
            let code = TOTPGenerator.code(secret: sha256Seed, at: Date(timeIntervalSince1970: time), algorithm: .sha256, digits: 8)
            XCTAssertEqual(code, expected, "SHA256 at \(time)")
        }
    }

    func testRFC6238SHA512Vectors() {
        for (time, _, _, expected) in vectors {
            let code = TOTPGenerator.code(secret: sha512Seed, at: Date(timeIntervalSince1970: time), algorithm: .sha512, digits: 8)
            XCTAssertEqual(code, expected, "SHA512 at \(time)")
        }
    }

    func testRFC4226HOTPVectorsWithSixDigits() {
        let expected = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"]
        for (counter, code) in expected.enumerated() {
            XCTAssertEqual(TOTPGenerator.hotp(secret: sha1Seed, counter: UInt64(counter), algorithm: .sha1, digits: 6), code)
        }
    }

    func testSixDigitCodeIsTheLastDigitsOfTheEightDigitOne() {
        let date = Date(timeIntervalSince1970: 1_111_111_109)
        XCTAssertEqual(TOTPGenerator.code(secret: sha1Seed, at: date, digits: 6), "081804")
    }

    func testSixtySecondPeriodUsesItsOwnCounter() {
        XCTAssertEqual(TOTPGenerator.counter(at: Date(timeIntervalSince1970: 119), period: 60), 1)
        XCTAssertEqual(TOTPGenerator.counter(at: Date(timeIntervalSince1970: 120), period: 60), 2)
        // Same code all along one 60 s period.
        let first = TOTPGenerator.code(secret: sha1Seed, at: Date(timeIntervalSince1970: 120), period: 60)
        let last = TOTPGenerator.code(secret: sha1Seed, at: Date(timeIntervalSince1970: 179), period: 60)
        XCTAssertEqual(first, last)
    }

    func testCountdown() {
        XCTAssertEqual(TOTPGenerator.secondsRemaining(at: Date(timeIntervalSince1970: 0), period: 30), 30)
        XCTAssertEqual(TOTPGenerator.secondsRemaining(at: Date(timeIntervalSince1970: 29), period: 30), 1)
        XCTAssertEqual(TOTPGenerator.secondsRemaining(at: Date(timeIntervalSince1970: 25.5), period: 30), 5)
        XCTAssertEqual(TOTPGenerator.progressRemaining(at: Date(timeIntervalSince1970: 15), period: 30), 0.5, accuracy: 0.0001)
    }

    func testCodeStateTurnsRedInTheLastFiveSeconds() {
        let account = AuthenticatorAccount(issuer: "X", accountName: "y", secret: sha1Seed)
        XCTAssertFalse(account.codeState(at: Date(timeIntervalSince1970: 24)).isExpiring)
        XCTAssertTrue(account.codeState(at: Date(timeIntervalSince1970: 25)).isExpiring)
        XCTAssertTrue(account.codeState(at: Date(timeIntervalSince1970: 29)).isExpiring)
    }

    func testFormattingSplitsTheCodeInHalves() {
        XCTAssertEqual(TOTPGenerator.formatted("123456"), "123 456")
        XCTAssertEqual(TOTPGenerator.formatted("12345678"), "1234 5678")
        XCTAssertEqual(StackOTPCodeText.mask(for: "123 456"), "••• •••")
    }
}
