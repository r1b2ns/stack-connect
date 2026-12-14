import Foundation

/// Version strings as they are matched across stores: "2.6", "2.6.0" and
/// "v2.6.0" are the same version.
enum VersionString {

    /// The matching key of `raw`: trimmed, lowercased, without a leading "v"
    /// or a trailing " (build)" Play Console adds to release names, and
    /// without trailing ".0" components ("2.6.0" → "2.6", "3.0.0" → "3").
    /// `nil` for an empty string.
    static func normalized(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !value.isEmpty else {
            return nil
        }
        // "4.2.0 (4210)" → "4.2.0"
        if let parenthesis = value.firstIndex(of: "("), parenthesis != value.startIndex {
            value = String(value[..<parenthesis]).trimmingCharacters(in: .whitespaces)
        }
        if value.hasPrefix("v"), value.dropFirst().first?.isNumber == true {
            value.removeFirst()
        }
        var components = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        while components.count > 1, let last = components.last, Int(last) == 0 {
            components.removeLast()
        }
        let result = components.joined(separator: ".")
        return result.isEmpty ? nil : result
    }

    /// Numeric components compared one by one ("2.10" > "2.9"), missing ones
    /// as 0, a non-numeric component by string order.
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = (normalized(lhs) ?? lhs).split(separator: ".").map(String.init)
        let right = (normalized(rhs) ?? rhs).split(separator: ".").map(String.init)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : "0"
            let b = index < right.count ? right[index] : "0"
            if let x = Int(a), let y = Int(b) {
                if x != y { return x < y ? .orderedAscending : .orderedDescending }
            } else if a != b {
                return a.compare(b, options: .numeric)
            }
        }
        return .orderedSame
    }
}
