import Foundation

/// Conversions between a `FlagValue` and the text a service stores (Remote
/// Config keeps every value as a string).
///
/// A text becomes a typed value only when that value prints back to the very
/// same text, so a read → write round trip never rewrites what the user
/// stored (`"0.10"`, `"yes"`, `"TRUE"` stay strings). Anything else is kept as
/// `.string(text)`.
extension FlagValue {

    /// The value of `text` for a flag of `type`.
    init(text: String, as type: FlagValueType) {
        switch type {
        case .bool:
            switch text {
            case "true": self = .bool(true)
            case "false": self = .bool(false)
            default: self = .string(text)
            }
        case .number:
            if let number = Double(text), number.isFinite, Self.format(number) == text {
                self = .number(number)
            } else {
                self = .string(text)
            }
        case .json:
            self = .json(text)
        case .string:
            self = .string(text)
        }
    }

    /// The text the service stores for this value.
    var text: String {
        switch self {
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return Self.format(value)
        case .string(let value): return value
        case .json(let value): return value
        }
    }

    /// Integral values print without a fraction (`5`, not `5.0`); the others
    /// use Swift's shortest round-tripping form.
    static func format(_ number: Double) -> String {
        if number.rounded() == number, abs(number) < 1e15 {
            return String(Int64(number))
        }
        return String(number)
    }
}
