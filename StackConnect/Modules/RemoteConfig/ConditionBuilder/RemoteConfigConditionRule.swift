import Foundation

// Rule builder of a Remote Config condition ("Define a new condition" in the
// Firebase console): typed rules compiled into the condition `expression`.
//
// Syntax source: https://firebase.google.com/docs/remote-config/condition-reference
// Every rule compiles to one element of that reference; rules are joined
// with ` && ` (the only logical operator, spaces required on both sides).

// MARK: - Rule type

/// What a rule targets: the console's "Applies if…" menu.
enum RemoteConfigRuleType: String, CaseIterable, Identifiable, Sendable {
    case app
    case appVersion
    case buildNumber
    case platform
    case country
    case language
    case userProperty
    case userAudience
    case randomPercentile
    case dateTime
    case firstOpen
    case installationId
    case customSignal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .app: return String(localized: "App")
        case .appVersion: return String(localized: "App version")
        case .buildNumber: return String(localized: "Build number")
        case .platform: return String(localized: "Platform")
        case .country: return String(localized: "Country/Region")
        case .language: return String(localized: "Languages")
        case .userProperty: return String(localized: "User property")
        case .userAudience: return String(localized: "User audience(s)")
        case .randomPercentile: return String(localized: "User in random percentile")
        case .dateTime: return String(localized: "Date/time")
        case .firstOpen: return String(localized: "First open")
        case .installationId: return String(localized: "Installation ID")
        case .customSignal: return String(localized: "Custom signal")
        }
    }

    var iconName: String {
        switch self {
        case .app: return "app"
        case .appVersion: return "number.square"
        case .buildNumber: return "hammer"
        case .platform: return "iphone"
        case .country: return "globe"
        case .language: return "character.bubble"
        case .userProperty: return "person.text.rectangle"
        case .userAudience: return "person.3"
        case .randomPercentile: return "percent"
        case .dateTime: return "calendar"
        case .firstOpen: return "clock.arrow.circlepath"
        case .installationId: return "iphone.gen3.radiowaves.left.and.right"
        case .customSignal: return "antenna.radiowaves.left.and.right"
        }
    }

    /// The operators the reference documents for the element.
    var operators: [RemoteConfigRuleOperator] {
        switch self {
        case .app:
            // The reference documents `==` only; `!=` is offered on request,
            // like the Platform rule.
            return [.equals, .notEquals]
        case .appVersion, .buildNumber, .userProperty, .customSignal:
            return RemoteConfigRuleOperator.stringOperators + RemoteConfigRuleOperator.comparisonOperators
        case .platform:
            return [.equals, .notEquals]
        case .country, .language, .installationId:
            return [.inList]
        case .userAudience:
            return [.inAtLeastOne, .notInAtLeastOne, .inAll, .notInAll]
        case .randomPercentile:
            return [.lessThanOrEqual, .greaterThan, .between]
        case .dateTime, .firstOpen:
            return [.before, .after]
        }
    }

    /// The rule names a key (`app.userProperty['name']`, `app.customSignal['key']`).
    var needsKey: Bool {
        self == .userProperty || self == .customSignal
    }
}

// MARK: - Operator

enum RemoteConfigRuleOperator: String, CaseIterable, Identifiable, Sendable {
    // Numeric / version comparisons
    case equals
    case notEquals
    case lessThan
    case lessThanOrEqual
    case greaterThan
    case greaterThanOrEqual
    // String operators
    case contains
    case notContains
    case exactlyMatches
    case matches
    // Lists
    case inList
    // Audiences
    case inAtLeastOne
    case notInAtLeastOne
    case inAll
    case notInAll
    // Percentile
    case between
    // Date/time
    case before
    case after

    var id: String { rawValue }

    static let comparisonOperators: [RemoteConfigRuleOperator] = [
        .lessThan, .lessThanOrEqual, .equals, .notEquals, .greaterThanOrEqual, .greaterThan
    ]
    static let stringOperators: [RemoteConfigRuleOperator] = [.contains, .notContains, .exactlyMatches, .matches]

    var isComparison: Bool { Self.comparisonOperators.contains(self) }

    /// The comparison symbol of the expression (`<`, `<=`, `==`, `!=`, `>=`, `>`).
    var symbol: String? {
        switch self {
        case .equals: return "=="
        case .notEquals: return "!="
        case .lessThan: return "<"
        case .lessThanOrEqual, .before: return "<="
        case .greaterThan, .after: return ">"
        case .greaterThanOrEqual: return ">="
        default: return nil
        }
    }

    /// The method of a list operator (`.contains([...])`, `.inAll([...])`).
    var method: String? {
        switch self {
        case .contains: return "contains"
        case .notContains: return "notContains"
        case .exactlyMatches: return "exactlyMatches"
        case .matches: return "matches"
        case .inAtLeastOne: return "inAtLeastOne"
        case .notInAtLeastOne: return "notInAtLeastOne"
        case .inAll: return "inAll"
        case .notInAll: return "notInAll"
        default: return nil
        }
    }

    /// The label shown in the operator menu of a rule of `type`.
    func title(for type: RemoteConfigRuleType) -> String {
        switch self {
        case .equals:
            return type == .app || type == .platform ? String(localized: "is") : "=="
        case .notEquals:
            return type == .app || type == .platform ? String(localized: "is not") : "!="
        case .lessThan: return "<"
        case .lessThanOrEqual: return "<="
        case .greaterThan: return ">"
        case .greaterThanOrEqual: return ">="
        case .contains: return String(localized: "contains")
        case .notContains: return String(localized: "does not contain")
        case .exactlyMatches: return String(localized: "exactly matches")
        case .matches: return String(localized: "matches regex")
        case .inList: return String(localized: "is one of")
        case .inAtLeastOne: return String(localized: "in at least one of")
        case .notInAtLeastOne: return String(localized: "not in at least one of")
        case .inAll: return String(localized: "in all of")
        case .notInAll: return String(localized: "not in all of")
        case .between: return String(localized: "between")
        case .before: return String(localized: "on or before")
        case .after: return String(localized: "after")
        }
    }
}

// MARK: - Value input

/// The kind of value a rule needs for its type and operator.
enum RemoteConfigRuleValueInput: Equatable, Sendable {
    /// One value (app ID, a version to compare to).
    case text
    /// One or more values (`[...]` list).
    case list
    case platform
    /// One percentage (0–100).
    case percent
    /// A percentage range (`between a and b`).
    case percentRange
    /// A date and time in a time zone.
    case date
}

/// The operating systems of `device.os` (Apple or Android, per the reference).
enum RemoteConfigPlatform: String, CaseIterable, Identifiable, Sendable {
    case ios
    case android

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ios: return "iOS"
        case .android: return "Android"
        }
    }
}

// MARK: - Rule

/// One rule of a condition: a type, an operator and the values the pair
/// needs. Values of every input kind are kept so switching the operator back
/// and forth doesn't lose what was typed.
struct RemoteConfigConditionRule: Identifiable, Equatable, Sendable {

    let id: UUID
    private(set) var type: RemoteConfigRuleType
    var op: RemoteConfigRuleOperator
    /// User property name or custom signal key.
    var key = ""
    /// The single value (`.text`).
    var value = ""
    /// The list values (`.list`).
    var values: [String] = []
    var platform: RemoteConfigPlatform = .ios
    /// Optional seed of `percent('seed')`; the default seed when empty.
    var percentSeed = ""
    /// The percentage of `<=` / `>`.
    var percent: Double = 10
    var percentLower: Double = 0
    var percentUpper: Double = 10
    var date: Date
    /// IANA time zone of `date` (`America/Los_Angeles`).
    var timeZoneId: String
    /// App rule: the app ID is typed instead of picked from the project's
    /// apps (no apps loaded, or the user chose to). UI state only.
    var usesManualAppId = false

    init(
        id: UUID = UUID(),
        type: RemoteConfigRuleType = .app,
        date: Date = Date(),
        timeZoneId: String = TimeZone.current.identifier
    ) {
        self.id = id
        self.type = type
        self.op = type.operators[0]
        self.date = date
        self.timeZoneId = timeZoneId
    }

    /// A fresh rule of `newType`, same identity, date and time zone.
    func changingType(to newType: RemoteConfigRuleType) -> RemoteConfigConditionRule {
        guard newType != type else { return self }
        return RemoteConfigConditionRule(id: id, type: newType, date: date, timeZoneId: timeZoneId)
    }

    var input: RemoteConfigRuleValueInput {
        switch type {
        case .app:
            return .text
        case .appVersion, .buildNumber, .userProperty, .customSignal:
            return op.isComparison ? .text : .list
        case .platform:
            return .platform
        case .country, .language, .installationId, .userAudience:
            return .list
        case .randomPercentile:
            return op == .between ? .percentRange : .percent
        case .dateTime, .firstOpen:
            return .date
        }
    }

    /// Every required value is filled and valid.
    var isComplete: Bool { expression != nil }

    /// The element of the reference this rule compiles to; `nil` while incomplete.
    var expression: String? {
        switch type {
        case .app:
            guard let symbol = op.symbol, let appId = Self.nonEmpty(value) else { return nil }
            return "app.id \(symbol) \(Self.quoted(appId))"
        case .appVersion:
            return element("app.version", isValidComparisonValue: Self.isNumericVersion)
        case .buildNumber:
            return element("app.build", isValidComparisonValue: Self.isNumericVersion)
        case .userProperty:
            guard let name = Self.nonEmpty(key) else { return nil }
            return element("app.userProperty[\(Self.quoted(name))]", isValidComparisonValue: Self.isNumber)
        case .customSignal:
            guard let name = Self.nonEmpty(key) else { return nil }
            return element("app.customSignal[\(Self.quoted(name))]", isValidComparisonValue: Self.isNumber)
        case .platform:
            guard let symbol = op.symbol else { return nil }
            return "device.os \(symbol) \(Self.quoted(platform.rawValue))"
        case .country:
            // ISO 3166-1 alpha-2, lowercase like the reference's sample.
            guard let list = Self.list(values.map { $0.lowercased() }) else { return nil }
            return "device.country in \(list)"
        case .language:
            guard let list = Self.list(values) else { return nil }
            return "device.language in \(list)"
        case .installationId:
            guard let list = Self.list(values) else { return nil }
            return "app.firebaseInstallationId in \(list)"
        case .userAudience:
            guard let method = op.method, let list = Self.list(values) else { return nil }
            return "app.audiences.\(method)(\(list))"
        case .randomPercentile:
            return percentExpression
        case .dateTime:
            guard let symbol = op.symbol, let stamp = timestamp else { return nil }
            return "dateTime \(symbol) dateTime(\(stamp))"
        case .firstOpen:
            guard let symbol = op.symbol, let stamp = timestamp else { return nil }
            return "app.firstOpenTimestamp \(symbol) (\(stamp))"
        }
    }

    // MARK: - Compilation helpers

    /// `base.>=(['2.6.0'])` for a comparison, `base.contains(['a', 'b'])` for a
    /// string operator.
    private func element(_ base: String, isValidComparisonValue: (String) -> Bool) -> String? {
        if op.isComparison {
            guard let symbol = op.symbol, let target = Self.nonEmpty(value), isValidComparisonValue(target) else { return nil }
            return "\(base).\(symbol)([\(Self.quoted(target))])"
        }
        guard let method = op.method, let list = Self.list(values) else { return nil }
        return "\(base).\(method)(\(list))"
    }

    private var percentExpression: String? {
        let element = Self.nonEmpty(percentSeed).map { "percent(\(Self.quoted($0)))" } ?? "percent"
        switch op {
        case .lessThanOrEqual, .greaterThan:
            guard let symbol = op.symbol, Self.isPercentage(percent) else { return nil }
            return "\(element) \(symbol) \(Self.number(percent))"
        case .between:
            guard Self.isPercentage(percentLower), Self.isPercentage(percentUpper), percentLower < percentUpper else { return nil }
            return "\(element) between \(Self.number(percentLower)) and \(Self.number(percentUpper))"
        default:
            return nil
        }
    }

    /// `'2026-12-07T10:30:00', 'America/Sao_Paulo'`: `date` as wall-clock time
    /// in its time zone, ISO format without offset.
    private var timestamp: String? {
        guard let timeZone = TimeZone(identifier: timeZoneId) else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        // The identifier as chosen: `TimeZone` normalizes some (UTC → GMT).
        return "\(Self.quoted(formatter.string(from: date))), \(Self.quoted(timeZoneId))"
    }

    // MARK: - Values

    /// A single-quoted string literal, its single quotes escaped.
    static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "\\'") + "'"
    }

    /// `['a', 'b']`: trimmed, empty and repeated values dropped; `nil` when nothing is left.
    static func list(_ values: [String]) -> String? {
        var seen = Set<String>()
        let items = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !items.isEmpty else { return nil }
        return "[" + items.map(quoted).joined(separator: ", ") + "]"
    }

    static func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Numeric comparisons support numeric semantic versions only (`1.2.3`,
    /// no `-beta` suffix), per the reference.
    static func isNumericVersion(_ value: String) -> Bool {
        value.range(of: #"^\d+(\.\d+)*$"#, options: .regularExpression) != nil
    }

    static func isNumber(_ value: String) -> Bool {
        value.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil
    }

    static func isPercentage(_ value: Double) -> Bool {
        value.isFinite && value >= 0 && value <= 100
    }

    /// `10`, `12.5`, `0.000001`: no grouping, no trailing zeros, locale independent.
    static func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 6
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

// MARK: - Expression

enum RemoteConfigConditionExpression {

    /// The rules joined with ` && `; `nil` when there is no rule or one is incomplete.
    static func compile(_ rules: [RemoteConfigConditionRule]) -> String? {
        guard !rules.isEmpty else { return nil }
        var elements: [String] = []
        for rule in rules {
            guard let element = rule.expression else { return nil }
            elements.append(element)
        }
        return elements.joined(separator: " && ")
    }
}
