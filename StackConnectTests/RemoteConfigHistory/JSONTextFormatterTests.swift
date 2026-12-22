import XCTest
@testable import StackConnect

final class JSONTextFormatterTests: XCTestCase {

    func testReindentsAndSortsKeysAtEveryLevelButKeepsArrayOrder() {
        XCTAssertEqual(JSONTextFormatter.canonical(#"{"b":{"d":1,"c":[3,1,2]},"a":true}"#), """
        {
          "a": true,
          "b": {
            "c": [
              3,
              1,
              2
            ],
            "d": 1
          }
        }
        """)
    }

    func testTextStaysAsWritten() {
        let cases = [
            "1.10", "12345678901234567890", "0.1e-7", "-0", "1E+3", "123456789.123456789123456789",
            #""a\"b\\c\/\n\u00e9""#, #""café 🧗🏽‍♀️""#, "true", "false", "null", #""""#, "[]", "{}"
        ]
        for text in cases {
            XCTAssertEqual(JSONTextFormatter.canonical(" \n\t\(text)\r\n"), text)
        }
    }

    func testSameContentIsTheSameText() {
        XCTAssertEqual(JSONTextFormatter.canonical(#"{"a":1,"b":[1,2]}"#), JSONTextFormatter.canonical("{ \"b\" : [1, 2],\r\n \"a\" : 1 }"))
        XCTAssertNotEqual(JSONTextFormatter.canonical("[1,2]"), JSONTextFormatter.canonical("[2,1]"))
        XCTAssertNotEqual(JSONTextFormatter.canonical("1.0"), JSONTextFormatter.canonical("1.00"), "Another text, even if the same number")
    }

    func testARepeatedKeyIsKept() {
        XCTAssertEqual(JSONTextFormatter.canonical(#"{"b":0,"a":2,"a":1}"#), "{\n  \"a\": 2,\n  \"a\": 1,\n  \"b\": 0\n}")
    }

    func testInvalidJSONIsRefused() {
        let cases = ["", " ", "{", "[1,]", "{\"a\":1,}", "{a:1}", "{'a':1}", "01", "1.", ".5", "+1", "1e", "tru", "nullx", "1 2", "\"a", "\"\n\"",
                     #""\x""#, #""\u12g4""#, "NaN", "[1 2]", #"{"a" 1}"#, "-"]
        for text in cases {
            XCTAssertNil(JSONTextFormatter.canonical(text), text)
        }
    }

    func testTextNestedTooDeepIsRefusedInsteadOfOverflowing() {
        let depth = 100_000
        XCTAssertNil(JSONTextFormatter.canonical(String(repeating: "[", count: depth) + String(repeating: "]", count: depth)))
        XCTAssertNotNil(JSONTextFormatter.canonical(String(repeating: "[", count: 100) + String(repeating: "]", count: 100)))
    }
}
