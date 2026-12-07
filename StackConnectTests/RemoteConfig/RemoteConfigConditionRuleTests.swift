import XCTest
@testable import StackConnect

/// The rule builder's expression compiler against the syntax of
/// https://firebase.google.com/docs/remote-config/condition-reference
final class RemoteConfigConditionRuleTests: XCTestCase {

    private typealias Rule = RemoteConfigConditionRule

    private func rule(_ type: RemoteConfigRuleType, _ op: RemoteConfigRuleOperator? = nil, configure: (inout Rule) -> Void = { _ in }) -> Rule {
        var rule = Rule(type: type, timeZoneId: "UTC")
        if let op { rule.op = op }
        configure(&rule)
        return rule
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int, in timeZone: String) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: timeZone))
        return try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)))
    }

    // MARK: - App

    func testAppIdCompilesToEquality() {
        let sut = rule(.app) { $0.value = " 1:123:ios:abc " }

        XCTAssertEqual(sut.expression, "app.id == '1:123:ios:abc'")
        XCTAssertEqual(RemoteConfigRuleType.app.operators, [.equals, .notEquals])
    }

    func testAppIdIsNot() {
        let sut = rule(.app, .notEquals) { $0.value = "1:123:ios:abc" }

        XCTAssertEqual(sut.expression, "app.id != '1:123:ios:abc'")
        XCTAssertEqual(RemoteConfigRuleOperator.equals.title(for: .app), String(localized: "is"))
        XCTAssertEqual(RemoteConfigRuleOperator.notEquals.title(for: .app), String(localized: "is not"))
    }

    func testAppWithoutIdIsIncomplete() {
        XCTAssertFalse(rule(.app) { $0.value = "   " }.isComplete)
    }

    // MARK: - App version / build

    func testAppVersionComparisonsUseTheMethodForm() {
        let expected: [(RemoteConfigRuleOperator, String)] = [
            (.lessThan, "app.version.<(['2.6.0'])"),
            (.lessThanOrEqual, "app.version.<=(['2.6.0'])"),
            (.equals, "app.version.==(['2.6.0'])"),
            (.notEquals, "app.version.!=(['2.6.0'])"),
            (.greaterThanOrEqual, "app.version.>=(['2.6.0'])"),
            (.greaterThan, "app.version.>(['2.6.0'])")
        ]
        for (op, expression) in expected {
            XCTAssertEqual(rule(.appVersion, op) { $0.value = "2.6.0" }.expression, expression)
        }
    }

    func testAppVersionStringOperatorsTakeAList() {
        let expected: [(RemoteConfigRuleOperator, String)] = [
            (.contains, "app.version.contains(['2.6', 'beta'])"),
            (.notContains, "app.version.notContains(['2.6', 'beta'])"),
            (.exactlyMatches, "app.version.exactlyMatches(['2.6', 'beta'])"),
            (.matches, "app.version.matches(['2.6', 'beta'])")
        ]
        for (op, expression) in expected {
            XCTAssertEqual(rule(.appVersion, op) { $0.values = ["2.6", " beta ", "", "2.6"] }.expression, expression)
        }
    }

    func testNumericVersionComparisonRefusesSuffixes() {
        XCTAssertNil(rule(.appVersion, .greaterThanOrEqual) { $0.value = "2.6.0-beta" }.expression,
                     "Numeric comparisons support numeric semantic versions only")
        XCTAssertNil(rule(.appVersion, .greaterThanOrEqual) { $0.value = "" }.expression)
        XCTAssertNil(rule(.appVersion, .contains).expression, "A string operator needs at least one value")
    }

    func testBuildNumberCompilesOnAppBuild() {
        XCTAssertEqual(rule(.buildNumber, .greaterThan) { $0.value = "42" }.expression, "app.build.>(['42'])")
        XCTAssertEqual(rule(.buildNumber, .exactlyMatches) { $0.values = ["42", "43"] }.expression, "app.build.exactlyMatches(['42', '43'])")
        XCTAssertNil(rule(.buildNumber, .greaterThan) { $0.value = "abc" }.expression)
    }

    // MARK: - Platform

    func testPlatformCompilesOnDeviceOs() {
        XCTAssertEqual(rule(.platform).expression, "device.os == 'ios'")
        XCTAssertEqual(rule(.platform, .notEquals) { $0.platform = .android }.expression, "device.os != 'android'")
        XCTAssertEqual(RemoteConfigRuleType.platform.operators, [.equals, .notEquals])
    }

    // MARK: - Country / language / installation ID

    func testCountryIsALowercasedInList() {
        XCTAssertEqual(rule(.country) { $0.values = ["GB", "us"] }.expression, "device.country in ['gb', 'us']")
        XCTAssertFalse(rule(.country).isComplete)
    }

    func testLanguageIsAnInList() {
        XCTAssertEqual(rule(.language) { $0.values = ["en-US", "pt-BR"] }.expression, "device.language in ['en-US', 'pt-BR']")
    }

    func testInstallationIdIsAnInList() {
        XCTAssertEqual(rule(.installationId) { $0.values = ["eyJhbGciOiJFUzI1N_iIs5", "eapzYQai_g8flVQyfKoGs7"] }.expression,
                       "app.firebaseInstallationId in ['eyJhbGciOiJFUzI1N_iIs5', 'eapzYQai_g8flVQyfKoGs7']")
    }

    // MARK: - User property / custom signal

    func testUserPropertyStringAndNumericOperators() {
        XCTAssertEqual(rule(.userProperty, .exactlyMatches) { $0.key = "plan"; $0.values = ["premium"] }.expression,
                       "app.userProperty['plan'].exactlyMatches(['premium'])")
        XCTAssertEqual(rule(.userProperty, .contains) { $0.key = "plan"; $0.values = ["pro"] }.expression,
                       "app.userProperty['plan'].contains(['pro'])")
        XCTAssertEqual(rule(.userProperty, .notContains) { $0.key = "plan"; $0.values = ["free"] }.expression,
                       "app.userProperty['plan'].notContains(['free'])")
        XCTAssertEqual(rule(.userProperty, .matches) { $0.key = "plan"; $0.values = ["^pro.*$"] }.expression,
                       "app.userProperty['plan'].matches(['^pro.*$'])")
        XCTAssertEqual(rule(.userProperty, .greaterThanOrEqual) { $0.key = "level"; $0.value = "5" }.expression,
                       "app.userProperty['level'].>=(['5'])")
    }

    func testUserPropertyNeedsANameAndANumberToCompare() {
        XCTAssertNil(rule(.userProperty, .contains) { $0.values = ["pro"] }.expression, "No property name")
        XCTAssertNil(rule(.userProperty, .lessThan) { $0.key = "level"; $0.value = "ten" }.expression)
        XCTAssertTrue(RemoteConfigRuleType.userProperty.needsKey)
    }

    func testCustomSignalCompilesOnItsKey() {
        XCTAssertEqual(rule(.customSignal, .exactlyMatches) { $0.key = "tier"; $0.values = ["gold"] }.expression,
                       "app.customSignal['tier'].exactlyMatches(['gold'])")
        XCTAssertEqual(rule(.customSignal, .lessThan) { $0.key = "score"; $0.value = "10.5" }.expression,
                       "app.customSignal['score'].<(['10.5'])")
    }

    // MARK: - Audiences

    func testAudienceOperators() {
        let expected: [(RemoteConfigRuleOperator, String)] = [
            (.inAtLeastOne, "app.audiences.inAtLeastOne(['Audience 1', 'Audience 2'])"),
            (.notInAtLeastOne, "app.audiences.notInAtLeastOne(['Audience 1', 'Audience 2'])"),
            (.inAll, "app.audiences.inAll(['Audience 1', 'Audience 2'])"),
            (.notInAll, "app.audiences.notInAll(['Audience 1', 'Audience 2'])")
        ]
        for (op, expression) in expected {
            XCTAssertEqual(rule(.userAudience, op) { $0.values = ["Audience 1", "Audience 2"] }.expression, expression)
        }
    }

    // MARK: - Percentile

    func testPercentWithDefaultSeed() {
        XCTAssertEqual(rule(.randomPercentile, .lessThanOrEqual) { $0.percent = 10 }.expression, "percent <= 10")
        XCTAssertEqual(rule(.randomPercentile, .greaterThan) { $0.percent = 12.5 }.expression, "percent > 12.5")
        XCTAssertEqual(rule(.randomPercentile, .between) { $0.percentLower = 20; $0.percentUpper = 60 }.expression,
                       "percent between 20 and 60")
    }

    func testPercentWithSeed() {
        XCTAssertEqual(rule(.randomPercentile, .lessThanOrEqual) { $0.percentSeed = "keyName"; $0.percent = 10 }.expression,
                       "percent('keyName') <= 10")
        XCTAssertEqual(rule(.randomPercentile, .between) { $0.percentSeed = "seedName"; $0.percentLower = 60; $0.percentUpper = 80 }.expression,
                       "percent('seedName') between 60 and 80")
    }

    func testPercentKeepsSmallFractions() {
        XCTAssertEqual(rule(.randomPercentile, .lessThanOrEqual) { $0.percent = 0.000001 }.expression, "percent <= 0.000001")
    }

    func testPercentOutOfRangeIsIncomplete() {
        XCTAssertNil(rule(.randomPercentile, .lessThanOrEqual) { $0.percent = 101 }.expression)
        XCTAssertNil(rule(.randomPercentile, .greaterThan) { $0.percent = -1 }.expression)
        XCTAssertNil(rule(.randomPercentile, .between) { $0.percentLower = 60; $0.percentUpper = 20 }.expression)
        XCTAssertNil(rule(.randomPercentile, .between) { $0.percentLower = 20; $0.percentUpper = 20 }.expression)
    }

    // MARK: - Dates

    func testDateTimeInItsTimeZone() throws {
        let when = try date(2017, 3, 22, 13, 39, 44, in: "America/Los_Angeles")

        XCTAssertEqual(rule(.dateTime, .before) { $0.date = when; $0.timeZoneId = "America/Los_Angeles" }.expression,
                       "dateTime <= dateTime('2017-03-22T13:39:44', 'America/Los_Angeles')")
        XCTAssertEqual(rule(.dateTime, .after) { $0.date = when; $0.timeZoneId = "America/Los_Angeles" }.expression,
                       "dateTime > dateTime('2017-03-22T13:39:44', 'America/Los_Angeles')")
    }

    func testFirstOpenTimestamp() throws {
        let when = try date(2022, 10, 31, 14, 37, 47, in: "America/Los_Angeles")

        XCTAssertEqual(rule(.firstOpen, .before) { $0.date = when; $0.timeZoneId = "America/Los_Angeles" }.expression,
                       "app.firstOpenTimestamp <= ('2022-10-31T14:37:47', 'America/Los_Angeles')")
        XCTAssertEqual(rule(.firstOpen, .after) { $0.date = when; $0.timeZoneId = "UTC" }.expression,
                       "app.firstOpenTimestamp > ('2022-10-31T21:37:47', 'UTC')", "The same instant, written in the rule's time zone")
    }

    func testUnknownTimeZoneIsIncomplete() {
        XCTAssertNil(rule(.dateTime, .before) { $0.timeZoneId = "Mars/Olympus" }.expression)
    }

    // MARK: - Escaping

    func testSingleQuotesAreEscapedInEveryValue() {
        XCTAssertEqual(rule(.app) { $0.value = "it's" }.expression, #"app.id == 'it\'s'"#)
        XCTAssertEqual(rule(.userAudience) { $0.values = ["Rock 'n' roll"] }.expression,
                       #"app.audiences.inAtLeastOne(['Rock \'n\' roll'])"#)
        XCTAssertEqual(rule(.userProperty, .exactlyMatches) { $0.key = "user's plan"; $0.values = ["o'brien"] }.expression,
                       #"app.userProperty['user\'s plan'].exactlyMatches(['o\'brien'])"#)
        XCTAssertEqual(rule(.randomPercentile) { $0.percentSeed = "a'b"; $0.percent = 5 }.expression,
                       #"percent('a\'b') <= 5"#)
    }

    // MARK: - Rules together

    func testRulesAreJoinedWithAnd() {
        let rules = [
            rule(.app) { $0.value = "1:123:ios:abc" },
            rule(.appVersion, .greaterThanOrEqual) { $0.value = "2.6.0" },
            rule(.country) { $0.values = ["br"] }
        ]

        XCTAssertEqual(RemoteConfigConditionExpression.compile(rules),
                       "app.id == '1:123:ios:abc' && app.version.>=(['2.6.0']) && device.country in ['br']")
    }

    func testOneIncompleteRuleOrNoRuleCompilesToNothing() {
        XCTAssertNil(RemoteConfigConditionExpression.compile([]))
        XCTAssertNil(RemoteConfigConditionExpression.compile([rule(.platform), rule(.app)]))
    }

    // MARK: - Types

    func testChangingTheTypeResetsOperatorAndValuesButKeepsIdentity() {
        let original = rule(.userProperty, .greaterThan) { $0.key = "level"; $0.value = "5" }

        let changed = original.changingType(to: .userAudience)

        XCTAssertEqual(changed.id, original.id)
        XCTAssertEqual(changed.type, .userAudience)
        XCTAssertEqual(changed.op, .inAtLeastOne)
        XCTAssertEqual(changed.key, "")
        XCTAssertEqual(changed.value, "")
    }

    func testEveryTypeOffersOnlyDocumentedOperators() {
        for type in RemoteConfigRuleType.allCases {
            XCTAssertFalse(type.operators.isEmpty, type.rawValue)
            XCTAssertEqual(Rule(type: type).op, type.operators[0], type.rawValue)
        }
        XCTAssertEqual(RemoteConfigRuleType.randomPercentile.operators, [.lessThanOrEqual, .greaterThan, .between])
        XCTAssertEqual(RemoteConfigRuleType.dateTime.operators, [.before, .after])
    }
}
