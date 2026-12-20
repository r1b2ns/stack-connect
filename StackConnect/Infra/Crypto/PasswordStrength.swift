import Foundation

/// How hard a password is to guess, for the strength meter of a password
/// the user picks (full backup export). A rough, offline estimate: length
/// plus the kinds of characters used. Never logged with the password.
enum PasswordStrength: Int, Comparable, CaseIterable, Sendable {
    case empty
    case weak
    case fair
    case strong

    static func evaluate(_ password: String) -> PasswordStrength {
        guard !password.isEmpty else { return .empty }
        let length = password.count
        var classes = 0
        if password.contains(where: \.isLowercase) { classes += 1 }
        if password.contains(where: \.isUppercase) { classes += 1 }
        if password.contains(where: \.isNumber) { classes += 1 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { classes += 1 }

        if length >= 16 && classes >= 3 { return .strong }
        if length >= 12 && classes >= 2 { return .fair }
        if length >= 20 { return .strong }
        return .weak
    }

    /// The meter's fill, `0...1`.
    var fraction: Double {
        switch self {
        case .empty:  return 0
        case .weak:   return 1.0 / 3.0
        case .fair:   return 2.0 / 3.0
        case .strong: return 1
        }
    }

    var title: String {
        switch self {
        case .empty:
            return ""
        case .weak:
            return String(localized: "passwordStrength.weak", defaultValue: "Weak", comment: "Password strength meter: an easy to guess password.")
        case .fair:
            return String(localized: "passwordStrength.fair", defaultValue: "Fair", comment: "Password strength meter: a password of medium strength.")
        case .strong:
            return String(localized: "passwordStrength.strong", defaultValue: "Strong", comment: "Password strength meter: a hard to guess password.")
        }
    }

    static func < (lhs: PasswordStrength, rhs: PasswordStrength) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
