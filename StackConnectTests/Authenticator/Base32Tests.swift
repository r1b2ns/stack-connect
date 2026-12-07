import XCTest
@testable import StackConnect

/// RFC 4648 §10 vectors plus the leniency setup keys need.
final class Base32Tests: XCTestCase {

    func testRFC4648Vectors() throws {
        let vectors = [
            ("MY======", "f"),
            ("MZXQ====", "fo"),
            ("MZXW6===", "foo"),
            ("MZXW6YQ=", "foob"),
            ("MZXW6YTB", "fooba"),
            ("MZXW6YTBOI======", "foobar")
        ]
        for (encoded, plain) in vectors {
            XCTAssertEqual(try Base32.decode(encoded), Data(plain.utf8), encoded)
            XCTAssertEqual(Base32.encode(Data(plain.utf8)), encoded.replacingOccurrences(of: "=", with: ""))
        }
    }

    func testPaddingIsOptional() throws {
        XCTAssertEqual(try Base32.decode("MZXW6YQ"), Data("foob".utf8))
        XCTAssertEqual(try Base32.decode("MZXW6YTBOI"), Data("foobar".utf8))
    }

    func testLowercaseIsAccepted() throws {
        XCTAssertEqual(try Base32.decode("mzxw6ytboi"), Data("foobar".utf8))
    }

    func testSpacesAndHyphensAreIgnored() throws {
        XCTAssertEqual(try Base32.decode("mzxw 6ytb oi"), Data("foobar".utf8))
        XCTAssertEqual(try Base32.decode("  MZXW-6YTB-OI\n"), Data("foobar".utf8))
    }

    func testRFC6238SeedRoundTrips() throws {
        let seed = Data("12345678901234567890".utf8)
        XCTAssertEqual(Base32.encode(seed), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        XCTAssertEqual(try Base32.decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), seed)
    }

    func testInvalidCharactersAreRefused() {
        XCTAssertThrowsError(try Base32.decode("MZXW1YTB")) { error in
            XCTAssertEqual(error as? Base32.DecodingError, .invalidCharacter("1"))
        }
        XCTAssertThrowsError(try Base32.decode("MZXW8YTB"))
        XCTAssertThrowsError(try Base32.decode("MZXW!YTB"))
    }

    func testEmptyIsRefused() {
        XCTAssertThrowsError(try Base32.decode("   ")) { error in
            XCTAssertEqual(error as? Base32.DecodingError, .empty)
        }
        XCTAssertThrowsError(try Base32.decode("========"))
    }

    func testImpossibleLengthIsRefused() {
        XCTAssertThrowsError(try Base32.decode("A")) { error in
            XCTAssertEqual(error as? Base32.DecodingError, .invalidLength)
        }
        XCTAssertThrowsError(try Base32.decode("ABC"))
        XCTAssertThrowsError(try Base32.decode("ABCDEF"))
    }
}
