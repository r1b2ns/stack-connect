import XCTest
@testable import StackConnect

final class StackIssuerColorTests: XCTestCase {

    func testWellKnownIssuersGetTheirBrandColor() {
        XCTAssertEqual(StackIssuerColor.hex(for: "Apple ID"), 0x1C1C1E)
        XCTAssertEqual(StackIssuerColor.hex(for: "Apple"), 0x1C1C1E)
        XCTAssertEqual(StackIssuerColor.hex(for: "Google"), 0x1A73E8)
        XCTAssertEqual(StackIssuerColor.hex(for: "Firebase"), 0xE8710A)
        XCTAssertEqual(StackIssuerColor.hex(for: "GitHub"), 0x24292F)
        XCTAssertEqual(StackIssuerColor.hex(for: "Expo"), 0x4630EB)
        XCTAssertEqual(StackIssuerColor.hex(for: "AWS"), 0xB35A00)
        XCTAssertEqual(StackIssuerColor.hex(for: "Amazon Web Services"), 0xB35A00)
        XCTAssertEqual(StackIssuerColor.hex(for: "Microsoft"), 0x0078D4)
        XCTAssertEqual(StackIssuerColor.hex(for: "Digital Ocean"), 0x0069FF, "Matched without spaces")
    }

    func testMatchingIsCaseInsensitive() {
        XCTAssertEqual(StackIssuerColor.hex(for: "github"), StackIssuerColor.hex(for: "GitHub"))
        XCTAssertEqual(StackIssuerColor.hex(for: "GITHUB"), 0x24292F)
        XCTAssertEqual(StackIssuerColor.hex(for: "apple id"), 0x1C1C1E)
        XCTAssertEqual(StackIssuerColor.hex(for: "aws"), 0xB35A00)
    }

    func testFirebaseWinsOverGoogle() {
        XCTAssertEqual(StackIssuerColor.hex(for: "Firebase (Google)"), 0xE8710A)
    }

    func testBrandNamesInsideOtherWordsDoNotMatch() {
        // "Expo" is a whole word only: "Exposure" falls back to the palette.
        XCTAssertTrue(StackIssuerColor.palette.contains(StackIssuerColor.hex(for: "Exposure")))
    }

    func testUnknownIssuersUseAStableHashIntoThePalette() {
        // FNV-1a of "acme" is 0x45FD71AF, a fixed value on every launch.
        XCTAssertEqual(StackIssuerColor.stableHash("acme"), 0x45FD71AF)
        XCTAssertEqual(StackIssuerColor.hex(for: "Acme"), StackIssuerColor.palette[Int(0x45FD71AF % 10)])
        XCTAssertEqual(StackIssuerColor.hex(for: "Acme"), StackIssuerColor.hex(for: "Acme"))
        XCTAssertEqual(StackIssuerColor.hex(for: "Acme"), StackIssuerColor.hex(for: "ACME"))
        XCTAssertEqual(StackIssuerColor.palette.count, 10)
        XCTAssertEqual(Set(StackIssuerColor.palette).count, 10, "Distinct palette colors")
    }

    func testTheSixFakeIssuersGetSixDistinctColors() {
        let issuers = ["Apple ID", "Google", "Firebase", "GitHub", "Expo", "AWS"]

        XCTAssertEqual(Set(issuers.map(StackIssuerColor.hex(for:))).count, 6)
    }

    func testEveryColorKeepsTheWhiteInitialReadable() {
        let colors = StackIssuerColor.palette + StackIssuerColor.known.map(\.hex)
        for hex in colors {
            XCTAssertGreaterThanOrEqual(Self.contrastAgainstWhite(hex), 3.0, String(format: "#%06X", hex))
        }
        for hex in StackIssuerColor.palette {
            XCTAssertGreaterThanOrEqual(Self.contrastAgainstWhite(hex), 4.5, String(format: "#%06X", hex))
        }
    }

    /// WCAG 2 contrast ratio of white on `hex`.
    private static func contrastAgainstWhite(_ hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * channel(hex >> 16) + 0.7152 * channel(hex >> 8) + 0.0722 * channel(hex)
        return 1.05 / (luminance + 0.05)
    }
}
