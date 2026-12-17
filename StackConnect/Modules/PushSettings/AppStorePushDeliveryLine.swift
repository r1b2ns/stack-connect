import Foundation

/// The text of an app's "last delivery" line in Settings › Push › App Store
/// Connect ("Last delivery failed (HTTP 404) · 52 minutes ago").
///
/// Kept out of the view so the locale and the reference date can be injected:
/// the relative date must follow the app's language (`Locale.app`), not the
/// device's, and tests need a fixed "now".
enum AppStorePushDeliveryLine {

    /// The longest failure reason shown, so the line fits its `lineLimit(2)`.
    static let maxReasonLength = 60

    /// The line for `status`, or `nil` when nothing is shown.
    static func title(for status: AppStorePushDeliveryStatus,
                      now: Date = .now,
                      locale: Locale = .app) -> String? {
        switch status {
        case .unavailable:
            return nil
        case .removed:
            return String(localized: "Deleted in App Store Connect", comment: "Settings › Push › App Store Connect: the app's webhook was deleted directly in App Store Connect, so alerts stopped (a 'Recreate' button sits next to it).")
        case .none:
            return String(localized: "No deliveries in the last week", comment: "Settings › Push › App Store Connect: the app's webhook delivered nothing in the last 7 days.")
        case .pending(let date):
            return line(String(localized: "Delivery pending", comment: "Settings › Push › App Store Connect: App Store Connect is still delivering the last event."),
                        date, now: now, locale: locale)
        case .succeeded(let date):
            return line(String(localized: "Last delivery succeeded", comment: "Settings › Push › App Store Connect: the last event reached the push service."),
                        date, now: now, locale: locale)
        case .failed(let date, let httpStatusCode, let errorMessage):
            return line(failedTitle(httpStatusCode: httpStatusCode, errorMessage: errorMessage),
                        date, now: now, locale: locale)
        }
    }

    /// "Last delivery failed (HTTP 404)", "Last delivery failed (The request
    /// timed out)" or "Last delivery failed". The status code wins over the
    /// message; the message never shows a URL.
    static func failedTitle(httpStatusCode: Int?, errorMessage: String?) -> String {
        if let httpStatusCode {
            return String(localized: "Last delivery failed (HTTP \(httpStatusCode))",
                          comment: "Settings › Push › App Store Connect: the last event didn't reach the push service; %lld is the HTTP status code the endpoint answered (e.g. 404).")
        }
        if let reason = shortReason(errorMessage) {
            return String(localized: "Last delivery failed (\(reason))",
                          comment: "Settings › Push › App Store Connect: the last event didn't reach the push service; %@ is the short error App Store Connect reported (e.g. \"The request timed out\").")
        }
        return String(localized: "Last delivery failed", comment: "Settings › Push › App Store Connect: the last event didn't reach the push service (it is resent on the next sync).")
    }

    /// "Last delivery succeeded · 2 hours ago" (in `locale`'s language).
    static func line(_ title: String, _ date: Date?, now: Date = .now, locale: Locale = .app) -> String {
        guard let date else { return title }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return "\(title) · \(formatter.localizedString(for: date, relativeTo: now))"
    }

    /// `message` without any URL or host (it may name the endpoint, i.e. the
    /// relay), on one line, without trailing punctuation, capped at
    /// `maxReasonLength`. `nil` when nothing is left.
    static func shortReason(_ message: String?) -> String? {
        guard var text = message, !text.isEmpty else { return nil }
        text = removingURLs(from: text)
        // Brackets/quotes left empty by a removed URL: "error ()" -> "error".
        text = text.replacingOccurrences(of: #"\(\s*\)|\[\s*\]|<\s*>|"\s*"|'\s*'"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:;,-–—"))
        text = text.trimmingCharacters(in: edges)
        guard !text.isEmpty else { return nil }
        if text.count > maxReasonLength {
            text = String(text.prefix(maxReasonLength - 1)).trimmingCharacters(in: edges) + "…"
        }
        return text
    }

    private static func removingURLs(from text: String) -> String {
        // Anything with a scheme ("https://relay.example.com/hook?x=1").
        var result = text.replacingOccurrences(of: #"[A-Za-z][A-Za-z0-9+.\-]*://\S+"#, with: " ", options: .regularExpression)
        // Bare hosts and links ("relay.example.com/hook", "www.example.com").
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(result.startIndex..., in: result)
            for match in detector.matches(in: result, range: range).reversed() {
                guard let swiftRange = Range(match.range, in: result) else { continue }
                result.replaceSubrange(swiftRange, with: " ")
            }
        }
        return result
    }
}
