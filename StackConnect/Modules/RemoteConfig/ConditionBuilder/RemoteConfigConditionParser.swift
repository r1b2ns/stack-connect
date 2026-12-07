import Foundation

/// Reads a condition `expression` back into builder rules: the inverse of
/// `RemoteConfigConditionRule.expression`. Only the forms the builder writes
/// are understood (see `RemoteConfigConditionRule`); anything else (`||`,
/// parentheses, other elements or operators) makes the whole expression
/// unparseable, and the editor falls back to the raw expression.
enum RemoteConfigConditionParser {

    /// The rules of `expression`, joined by top-level ` && `; `nil` when one
    /// element isn't a form the builder writes.
    static func parse(_ expression: String) -> [RemoteConfigConditionRule]? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let elements = splitOnAnd(trimmed) else { return nil }
        var rules: [RemoteConfigConditionRule] = []
        for element in elements {
            guard let rule = parseElement(element), rule.isComplete else { return nil }
            rules.append(rule)
        }
        return rules
    }

    // MARK: - Splitting

    /// Splits on ` && ` outside quotes, brackets and parentheses; `nil` when
    /// the expression has an `||` there or unbalanced quotes/brackets.
    static func splitOnAnd(_ expression: String) -> [String]? {
        let chars = Array(expression)
        var parts: [String] = []
        var current = ""
        var depth = 0
        var inQuote = false
        var index = 0
        while index < chars.count {
            let char = chars[index]
            if inQuote {
                current.append(char)
                if char == "\\", index + 1 < chars.count, chars[index + 1] == "'" {
                    current.append(chars[index + 1])
                    index += 2
                    continue
                }
                if char == "'" { inQuote = false }
                index += 1
                continue
            }
            switch char {
            case "'":
                inQuote = true
            case "[", "(":
                depth += 1
            case "]", ")":
                depth -= 1
                if depth < 0 { return nil }
            case "&" where depth == 0 && index + 1 < chars.count && chars[index + 1] == "&":
                parts.append(current)
                current = ""
                index += 2
                continue
            case "|" where depth == 0 && index + 1 < chars.count && chars[index + 1] == "|":
                return nil
            default:
                break
            }
            current.append(char)
            index += 1
        }
        guard !inQuote, depth == 0 else { return nil }
        parts.append(current)
        let elements = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return elements.contains(where: \.isEmpty) ? nil : elements
    }

    // MARK: - Elements

    private static func parseElement(_ element: String) -> RemoteConfigConditionRule? {
        var scanner = Scanner(element)
        let rule: RemoteConfigConditionRule?
        if scanner.consume("app.id") {
            rule = parseAppId(&scanner)
        } else if scanner.consume("app.version") {
            rule = parseValueElement(&scanner, type: .appVersion)
        } else if scanner.consume("app.build") {
            rule = parseValueElement(&scanner, type: .buildNumber)
        } else if scanner.consume("app.userProperty") {
            rule = parseKeyedElement(&scanner, type: .userProperty)
        } else if scanner.consume("app.customSignal") {
            rule = parseKeyedElement(&scanner, type: .customSignal)
        } else if scanner.consume("app.audiences") {
            rule = parseAudiences(&scanner)
        } else if scanner.consume("app.firebaseInstallationId") {
            rule = parseInList(&scanner, type: .installationId)
        } else if scanner.consume("app.firstOpenTimestamp") {
            rule = parseDate(&scanner, type: .firstOpen)
        } else if scanner.consume("device.os") {
            rule = parsePlatform(&scanner)
        } else if scanner.consume("device.country") {
            rule = parseInList(&scanner, type: .country)
        } else if scanner.consume("device.language") {
            rule = parseInList(&scanner, type: .language)
        } else if scanner.consume("dateTime") {
            rule = parseDate(&scanner, type: .dateTime)
        } else if scanner.consume("percent") {
            rule = parsePercent(&scanner)
        } else {
            rule = nil
        }
        scanner.skipSpaces()
        return scanner.isAtEnd ? rule : nil
    }

    /// `app.id == 'x'` / `app.id != 'x'`
    private static func parseAppId(_ scanner: inout Scanner) -> RemoteConfigConditionRule? {
        let op: RemoteConfigRuleOperator
        if scanner.consumeSymbol("==") {
            op = .equals
        } else if scanner.consumeSymbol("!=") {
            op = .notEquals
        } else {
            return nil
        }
        guard let value = scanner.quoted() else { return nil }
        var rule = RemoteConfigConditionRule(type: .app)
        rule.op = op
        rule.value = value
        return rule
    }

    /// `.>=(['x'])` or `.contains(['a', 'b'])` after the element.
    private static func parseValueElement(_ scanner: inout Scanner, type: RemoteConfigRuleType, key: String = "") -> RemoteConfigConditionRule? {
        guard scanner.consume(".") else { return nil }
        var rule = RemoteConfigConditionRule(type: type)
        rule.key = key
        if let op = scanner.comparisonOperator() {
            guard scanner.consume("("), let values = scanner.list(), values.count == 1, scanner.consume(")") else { return nil }
            rule.op = op
            rule.value = values[0]
            return rule
        }
        for op in RemoteConfigRuleOperator.stringOperators {
            guard let method = op.method, scanner.consume(method + "(") else { continue }
            guard let values = scanner.list(), scanner.consume(")") else { return nil }
            rule.op = op
            rule.values = values
            return rule
        }
        return nil
    }

    /// `['name']` then a value element.
    private static func parseKeyedElement(_ scanner: inout Scanner, type: RemoteConfigRuleType) -> RemoteConfigConditionRule? {
        guard scanner.consume("["), let key = scanner.quoted(), scanner.consume("]") else { return nil }
        return parseValueElement(&scanner, type: type, key: key)
    }

    /// `.inAtLeastOne(['a'])` and the other audience methods.
    private static func parseAudiences(_ scanner: inout Scanner) -> RemoteConfigConditionRule? {
        guard scanner.consume(".") else { return nil }
        // Longest names first: `notInAtLeastOne` before `notInAll`, etc.
        let operators = RemoteConfigRuleType.userAudience.operators.sorted { ($0.method ?? "").count > ($1.method ?? "").count }
        for op in operators {
            guard let method = op.method, scanner.consume(method + "(") else { continue }
            guard let values = scanner.list(), scanner.consume(")") else { return nil }
            var rule = RemoteConfigConditionRule(type: .userAudience)
            rule.op = op
            rule.values = values
            return rule
        }
        return nil
    }

    /// `in ['a', 'b']`
    private static func parseInList(_ scanner: inout Scanner, type: RemoteConfigRuleType) -> RemoteConfigConditionRule? {
        scanner.skipSpaces()
        guard scanner.consume("in"), let values = scanner.list() else { return nil }
        var rule = RemoteConfigConditionRule(type: type)
        rule.values = values
        return rule
    }

    /// `== 'ios'` / `!= 'android'`
    private static func parsePlatform(_ scanner: inout Scanner) -> RemoteConfigConditionRule? {
        let op: RemoteConfigRuleOperator
        if scanner.consumeSymbol("==") {
            op = .equals
        } else if scanner.consumeSymbol("!=") {
            op = .notEquals
        } else {
            return nil
        }
        guard let value = scanner.quoted(), let platform = RemoteConfigPlatform(rawValue: value) else { return nil }
        var rule = RemoteConfigConditionRule(type: .platform)
        rule.op = op
        rule.platform = platform
        return rule
    }

    /// `[('seed')] <= 10`, `> 10`, `between 20 and 60`
    private static func parsePercent(_ scanner: inout Scanner) -> RemoteConfigConditionRule? {
        var rule = RemoteConfigConditionRule(type: .randomPercentile)
        if scanner.consume("(") {
            guard let seed = scanner.quoted(), scanner.consume(")") else { return nil }
            rule.percentSeed = seed
        }
        if scanner.consumeSymbol("<=") || scanner.consumeSymbol(">") {
            rule.op = scanner.lastSymbol == "<=" ? .lessThanOrEqual : .greaterThan
            guard let value = scanner.number() else { return nil }
            rule.percent = value
            return rule
        }
        scanner.skipSpaces()
        guard scanner.consume("between"), let lower = scanner.number() else { return nil }
        scanner.skipSpaces()
        guard scanner.consume("and"), let upper = scanner.number() else { return nil }
        rule.op = .between
        rule.percentLower = lower
        rule.percentUpper = upper
        return rule
    }

    /// `dateTime <= dateTime('stamp', 'tz')`, `app.firstOpenTimestamp > ('stamp', 'tz')`
    private static func parseDate(_ scanner: inout Scanner, type: RemoteConfigRuleType) -> RemoteConfigConditionRule? {
        let op: RemoteConfigRuleOperator
        if scanner.consumeSymbol("<=") {
            op = .before
        } else if scanner.consumeSymbol(">") {
            op = .after
        } else {
            return nil
        }
        scanner.skipSpaces()
        if type == .dateTime, !scanner.consume("dateTime") { return nil }
        guard scanner.consume("("), let stamp = scanner.quoted(), scanner.consume(","),
              let zone = scanner.quoted(), scanner.consume(")"),
              let timeZone = TimeZone(identifier: zone) else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let date = formatter.date(from: stamp) else { return nil }
        var rule = RemoteConfigConditionRule(type: type, date: date, timeZoneId: zone)
        rule.op = op
        return rule
    }

    // MARK: - Scanner

    /// A cursor over one element. Every `consume…` skips leading spaces and
    /// moves only when it matches.
    private struct Scanner {
        private let chars: [Character]
        private var index = 0
        private(set) var lastSymbol = ""

        init(_ text: String) { chars = Array(text) }

        var isAtEnd: Bool { index >= chars.count }

        mutating func skipSpaces() {
            while index < chars.count, chars[index].isWhitespace { index += 1 }
        }

        mutating func consume(_ literal: String) -> Bool {
            skipSpaces()
            let literalChars = Array(literal)
            guard index + literalChars.count <= chars.count,
                  Array(chars[index..<index + literalChars.count]) == literalChars else { return false }
            index += literalChars.count
            return true
        }

        /// A comparison symbol not followed by another `=`/`<`/`>`.
        mutating func consumeSymbol(_ symbol: String) -> Bool {
            let start = index
            guard consume(symbol) else { return false }
            if index < chars.count, "=<>".contains(chars[index]) {
                index = start
                return false
            }
            lastSymbol = symbol
            return true
        }

        /// `<=`, `>=`, `==`, `!=`, `<`, `>` (longest first).
        mutating func comparisonOperator() -> RemoteConfigRuleOperator? {
            let ordered: [RemoteConfigRuleOperator] = [.lessThanOrEqual, .greaterThanOrEqual, .equals, .notEquals, .lessThan, .greaterThan]
            for op in ordered {
                if let symbol = op.symbol, consumeSymbol(symbol) { return op }
            }
            return nil
        }

        /// A single-quoted string; `\'` is a quote.
        mutating func quoted() -> String? {
            skipSpaces()
            guard index < chars.count, chars[index] == "'" else { return nil }
            var cursor = index + 1
            var value = ""
            while cursor < chars.count {
                let char = chars[cursor]
                if char == "\\", cursor + 1 < chars.count, chars[cursor + 1] == "'" {
                    value.append("'")
                    cursor += 2
                    continue
                }
                if char == "'" {
                    index = cursor + 1
                    return value
                }
                value.append(char)
                cursor += 1
            }
            return nil
        }

        /// `['a', 'b']`, at least one value.
        mutating func list() -> [String]? {
            let start = index
            guard consume("[") else { return nil }
            var values: [String] = []
            while true {
                guard let value = quoted() else { index = start; return nil }
                values.append(value)
                if consume(",") { continue }
                if consume("]") { return values }
                index = start
                return nil
            }
        }

        /// A decimal number (`10`, `12.5`).
        mutating func number() -> Double? {
            skipSpaces()
            var cursor = index
            var text = ""
            while cursor < chars.count, chars[cursor].isNumber || chars[cursor] == "." || (cursor == index && chars[cursor] == "-") {
                text.append(chars[cursor])
                cursor += 1
            }
            guard let value = Double(text) else { return nil }
            index = cursor
            return value
        }
    }
}
