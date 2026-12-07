import XCTest
@testable import StackConnect

/// The expression parser is the inverse of the compiler: whatever the builder
/// writes reads back into the same rules; anything else is refused.
final class RemoteConfigConditionParserTests: XCTestCase {

    private typealias Rule = RemoteConfigConditionRule

    /// Whole seconds: the expression carries no fractions.
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    private func rule(_ type: RemoteConfigRuleType, _ op: RemoteConfigRuleOperator, configure: (inout Rule) -> Void = { _ in }) -> Rule {
        var rule = Rule(type: type, date: date, timeZoneId: "America/Sao_Paulo")
        rule.op = op
        configure(&rule)
        return rule
    }

    /// One complete rule per type and operator the builder offers.
    private var everyRule: [Rule] {
        var rules: [Rule] = []
        for type in RemoteConfigRuleType.allCases {
            for op in type.operators {
                rules.append(rule(type, op) { rule in
                    rule.key = "user's key"
                    switch type {
                    case .app: rule.value = "1:123:ios:abc"
                    case .userProperty, .customSignal: rule.value = "5"
                    default: rule.value = "2.6.0"
                    }
                    rule.values = ["en-US", "it's", "b\\c"]
                    rule.platform = .android
                    rule.percentSeed = "seed"
                    rule.percent = 12.5
                    rule.percentLower = 20
                    rule.percentUpper = 60
                })
            }
        }
        return rules
    }

    // MARK: - Round trips

    func testEveryTypeAndOperatorRoundTrips() throws {
        for original in everyRule {
            let expression = try XCTUnwrap(original.expression, "\(original.type) \(original.op)")

            let parsed = try XCTUnwrap(RemoteConfigConditionParser.parse(expression), expression)

            XCTAssertEqual(parsed.count, 1, expression)
            XCTAssertEqual(parsed.first?.type, original.type, expression)
            XCTAssertEqual(parsed.first?.op, original.op, expression)
            XCTAssertEqual(RemoteConfigConditionExpression.compile(parsed), expression, "compile(parse(x)) == x")
        }
    }

    func testAllRulesTogetherRoundTrip() throws {
        let expression = try XCTUnwrap(RemoteConfigConditionExpression.compile(everyRule))

        let parsed = try XCTUnwrap(RemoteConfigConditionParser.parse(expression))

        XCTAssertEqual(parsed.count, everyRule.count)
        XCTAssertEqual(RemoteConfigConditionExpression.compile(parsed), expression)
    }

    func testParsedValuesAreRestored() throws {
        let parsed = try XCTUnwrap(RemoteConfigConditionParser.parse(
            "app.userProperty['plan'].exactlyMatches(['premium', 'o\\'brien']) && percent('s') between 20 and 60 && dateTime > dateTime('2026-12-07T10:30:00', 'America/Sao_Paulo')"
        ))

        XCTAssertEqual(parsed[0].key, "plan")
        XCTAssertEqual(parsed[0].values, ["premium", "o'brien"])
        XCTAssertEqual(parsed[1].percentSeed, "s")
        XCTAssertEqual(parsed[1].percentLower, 20)
        XCTAssertEqual(parsed[1].percentUpper, 60)
        XCTAssertEqual(parsed[2].op, .after)
        XCTAssertEqual(parsed[2].timeZoneId, "America/Sao_Paulo")
    }

    func testExistingDemoExpressionsParse() {
        let expressions = [
            "device.os == 'ios'",
            "app.userProperty['beta_tester'].exactlyMatches(['true'])",
            "device.country in ['BR']",
            "app.id == '1:719305846211:ios:6d2b8e4a1c9f7e33'",
            "percent <= 10"
        ]
        for expression in expressions {
            XCTAssertNotNil(RemoteConfigConditionParser.parse(expression), expression)
        }
    }

    func testAppIdIsAndIsNotRoundTrip() throws {
        for (expression, op) in [("app.id == '1:1:ios:a'", RemoteConfigRuleOperator.equals), ("app.id != '1:1:ios:a'", .notEquals)] {
            let parsed = try XCTUnwrap(RemoteConfigConditionParser.parse(expression), expression)

            XCTAssertEqual(parsed.first?.type, .app)
            XCTAssertEqual(parsed.first?.op, op)
            XCTAssertEqual(parsed.first?.value, "1:1:ios:a")
            XCTAssertEqual(RemoteConfigConditionExpression.compile(parsed), expression)
        }
    }

    func testAndInsideQuotesDoesNotSplit() throws {
        let parsed = try XCTUnwrap(RemoteConfigConditionParser.parse("app.audiences.inAll(['Rock && roll', 'a || b'])"))

        XCTAssertEqual(parsed.first?.values, ["Rock && roll", "a || b"])
    }

    // MARK: - Unsupported

    func testUnsupportedExpressionsAreRefused() {
        let expressions = [
            "",
            "device.os == 'ios' || device.os == 'android'",
            "(device.os == 'ios')",
            "device.os == 'web'",
            "app.version >= '2.0'",
            "app.version.notContains([123, 456])",
            "dateTime < dateTime('2017-03-22T13:39:44')",
            "dateTime <= dateTime('2017-03-22T13:39:44')",
            "app.operatingSystemAndVersion.inOne([operatingSystemName('Macintosh').version.==('10.15')])",
            "version(app.customSignal['v']) >= '1.0'",
            "app.unknown == 'x'",
            "device.os == 'ios' && ",
            "app.id == 'unterminated",
            "percent <= 101",
            "app.version.>=(['1', '2'])"
        ]
        for expression in expressions {
            XCTAssertNil(RemoteConfigConditionParser.parse(expression), expression)
        }
    }

    func testSplittingRespectsQuotesAndBrackets() {
        XCTAssertEqual(RemoteConfigConditionParser.splitOnAnd("a == 'x && y' && b in ['1', '2']"), ["a == 'x && y'", "b in ['1', '2']"])
        XCTAssertNil(RemoteConfigConditionParser.splitOnAnd("a || b"))
        XCTAssertNil(RemoteConfigConditionParser.splitOnAnd("a in ['x'"))
    }
}
