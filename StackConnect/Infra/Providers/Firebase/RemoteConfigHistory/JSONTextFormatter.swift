import Foundation

// MARK: - Node

/// JSON kept as its own text: numbers, strings and literals stay exactly as
/// written (`1.10`, `12345678901234567890`, `\u00e9`), which
/// `JSONSerialization` would change.
indirect enum JSONTextNode: Equatable, Sendable {

    struct Member: Equatable, Sendable {
        /// The key with its quotes, as written.
        let key: String
        var value: JSONTextNode
    }

    case object([Member])
    case array([JSONTextNode])
    /// A string (quotes included), a number, `true`, `false` or `null`.
    case scalar(String)
}

// MARK: - Formatter

/// Re-indents JSON and sorts the keys of its objects, so two texts with the
/// same content are the same text. Arrays keep their order: it matters.
enum JSONTextFormatter {

    /// Deeper text is not treated as JSON (it would overflow the stack).
    static let maxDepth = 200

    /// `text` re-indented with sorted keys; `nil` when it isn't valid JSON.
    static func canonical(_ text: String) -> String? {
        parse(text).map(canonical)
    }

    static func canonical(_ node: JSONTextNode) -> String {
        var output = ""
        write(node, indent: 0, to: &output)
        return output
    }

    static func parse(_ text: String) -> JSONTextNode? {
        var parser = JSONTextParser(bytes: Array(text.utf8))
        return parser.parseDocument()
    }

    // MARK: Writing

    private static func write(_ node: JSONTextNode, indent: Int, to output: inout String) {
        switch node {
        case .scalar(let text):
            output += text
        case .array(let items):
            writeItems(items, open: "[", close: "]", indent: indent, to: &output) { item, output in
                write(item, indent: indent + 1, to: &output)
            }
        case .object(let members):
            // A repeated key keeps its own order: sorting by position too.
            let sorted = members.enumerated()
                .sorted { ($0.element.key, $0.offset) < ($1.element.key, $1.offset) }
                .map(\.element)
            writeItems(sorted, open: "{", close: "}", indent: indent, to: &output) { member, output in
                output += member.key + ": "
                write(member.value, indent: indent + 1, to: &output)
            }
        }
    }

    private static func writeItems<Item>(_ items: [Item], open: String, close: String, indent: Int,
                                         to output: inout String, item write: (Item, inout String) -> Void) {
        output += open
        for (index, item) in items.enumerated() {
            output += index == 0 ? "\n" : ",\n"
            output += String(repeating: "  ", count: indent + 1)
            write(item, &output)
        }
        if !items.isEmpty {
            output += "\n" + String(repeating: "  ", count: indent)
        }
        output += close
    }
}

// MARK: - Parser

/// A strict JSON reader (RFC 8259) over UTF-8 bytes.
private struct JSONTextParser {

    let bytes: [UInt8]
    var index = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func parseDocument() -> JSONTextNode? {
        guard let node = parseValue(depth: 0) else { return nil }
        skipWhitespace()
        return index == bytes.count ? node : nil
    }

    private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    private mutating func skipWhitespace() {
        while let byte = current, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { index += 1 }
    }

    /// Skips spaces, then consumes `character` when it is next.
    private mutating func consume(_ character: Unicode.Scalar) -> Bool {
        skipWhitespace()
        guard current == UInt8(ascii: character) else { return false }
        index += 1
        return true
    }

    private mutating func parseValue(depth: Int) -> JSONTextNode? {
        guard depth <= JSONTextFormatter.maxDepth else { return nil }
        skipWhitespace()
        switch current {
        case UInt8(ascii: "{"): return parseObject(depth: depth)
        case UInt8(ascii: "["): return parseArray(depth: depth)
        case UInt8(ascii: "\""): return parseString().map(JSONTextNode.scalar)
        case UInt8(ascii: "t"): return parseLiteral("true")
        case UInt8(ascii: "f"): return parseLiteral("false")
        case UInt8(ascii: "n"): return parseLiteral("null")
        default: return parseNumber()
        }
    }

    private mutating func parseObject(depth: Int) -> JSONTextNode? {
        index += 1
        var members: [JSONTextNode.Member] = []
        if consume("}") { return .object(members) }
        while true {
            skipWhitespace()
            guard let key = parseString(), consume(":"), let value = parseValue(depth: depth + 1) else { return nil }
            members.append(.init(key: key, value: value))
            if consume(",") { continue }
            return consume("}") ? .object(members) : nil
        }
    }

    private mutating func parseArray(depth: Int) -> JSONTextNode? {
        index += 1
        var items: [JSONTextNode] = []
        if consume("]") { return .array(items) }
        while true {
            guard let item = parseValue(depth: depth + 1) else { return nil }
            items.append(item)
            if consume(",") { continue }
            return consume("]") ? .array(items) : nil
        }
    }

    private mutating func parseLiteral(_ literal: String) -> JSONTextNode? {
        let expected = Array(literal.utf8)
        guard index + expected.count <= bytes.count, Array(bytes[index..<index + expected.count]) == expected else { return nil }
        index += expected.count
        return .scalar(literal)
    }

    private mutating func parseString() -> String? {
        guard current == UInt8(ascii: "\"") else { return nil }
        let start = index
        index += 1
        while let byte = current {
            index += 1
            switch byte {
            case UInt8(ascii: "\""):
                return text(from: start)
            case UInt8(ascii: "\\"):
                guard parseEscape() else { return nil }
            case 0..<0x20:
                return nil
            default:
                continue
            }
        }
        return nil
    }

    private mutating func parseEscape() -> Bool {
        guard let escaped = current else { return false }
        index += 1
        if escaped == UInt8(ascii: "u") {
            guard index + 4 <= bytes.count, bytes[index..<index + 4].allSatisfy(Self.isHexDigit) else { return false }
            index += 4
            return true
        }
        return "\"\\/bfnrt".utf8.contains(escaped)
    }

    private mutating func parseNumber() -> JSONTextNode? {
        let start = index
        if current == UInt8(ascii: "-") { index += 1 }
        if current == UInt8(ascii: "0") {
            index += 1
        } else {
            guard skipDigits() else { return nil }
        }
        if current == UInt8(ascii: ".") {
            index += 1
            guard skipDigits() else { return nil }
        }
        if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
            index += 1
            if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { index += 1 }
            guard skipDigits() else { return nil }
        }
        return .scalar(text(from: start))
    }

    /// `false` when there is no digit.
    private mutating func skipDigits() -> Bool {
        let start = index
        while let byte = current, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) { index += 1 }
        return index > start
    }

    private func text(from start: Int) -> String {
        String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "f"), UInt8(ascii: "A")...UInt8(ascii: "F"): return true
        default: return false
        }
    }
}
