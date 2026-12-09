import Foundation

/// A `{label} ——— {value}` fact of the feedback detail.
struct BetaFeedbackFact: Identifiable, Equatable {
    let label: String
    let value: String

    var id: String { label }
}

/// Formats a feedback's build and device facts for the detail screen.
/// Unknown values are left out.
enum BetaFeedbackFacts {

    static func build(_ feedback: BetaFeedbackModel) -> [BetaFeedbackFact] {
        [
            fact(String(localized: "Build"), feedback.buildNumber),
            fact(String(localized: "Bundle ID"), feedback.buildBundleId),
            fact(String(localized: "Platform"), feedback.appPlatform.map(BetaFeedbackModel.platformName)),
            fact(String(localized: "Uploaded", comment: "TestFlight feedback: when the build the feedback was sent from was uploaded."),
                 feedback.buildUploadedDate.map(formatDate))
        ].compactMap { $0 }
    }

    static func device(_ feedback: BetaFeedbackModel) -> [BetaFeedbackFact] {
        [
            fact(String(localized: "Model", comment: "TestFlight feedback: the device model, e.g. iPhone 16 Pro."), feedback.deviceModel),
            fact(String(localized: "OS Version", comment: "TestFlight feedback: the device's operating system version."), osVersion(feedback)),
            fact(String(localized: "Device Family", comment: "TestFlight feedback: the device family, e.g. iPhone or iPad."), feedback.deviceFamily.map(deviceFamily)),
            fact(String(localized: "Locale", comment: "TestFlight feedback: the device's language and region."), feedback.locale.map(locale)),
            fact(String(localized: "Time Zone", comment: "TestFlight feedback: the device's time zone."), feedback.timeZone),
            fact(String(localized: "Battery", comment: "TestFlight feedback: the device's battery level."), feedback.batteryPercentage.map(percent)),
            fact(String(localized: "Connection", comment: "TestFlight feedback: the device's network connection (Wi-Fi, cellular)."), feedback.connectionType.map(connection)),
            fact(String(localized: "Architecture", comment: "TestFlight feedback: the device's CPU architecture, e.g. arm64e."), feedback.architecture),
            fact(String(localized: "Disk Free", comment: "TestFlight feedback: free / total disk space of the device."), disk(feedback)),
            fact(String(localized: "Screen Size", comment: "TestFlight feedback: the device's screen size in points."), screenSize(feedback)),
            fact(String(localized: "App Uptime", comment: "TestFlight feedback: how long the app had been running when the feedback was sent."), feedback.appUptimeInMilliseconds.map(uptime)),
            fact(String(localized: "Paired Apple Watch", comment: "TestFlight feedback: the Apple Watch paired with the tester's iPhone."), feedback.pairedAppleWatch)
        ].compactMap { $0 }
    }

    // MARK: - Formatting

    private static func fact(_ label: String, _ value: String?) -> BetaFeedbackFact? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return BetaFeedbackFact(label: label, value: value)
    }

    private static func osVersion(_ feedback: BetaFeedbackModel) -> String? {
        guard let version = feedback.osVersion else { return nil }
        guard let platform = feedback.devicePlatform else { return version }
        return "\(BetaFeedbackModel.platformName(platform)) \(version)"
    }

    static func deviceFamily(_ raw: String) -> String {
        switch raw.uppercased() {
        case "IPHONE":      return "iPhone"
        case "IPAD":        return "iPad"
        case "IPOD":        return "iPod touch"
        case "MAC":         return "Mac"
        case "APPLE_TV":    return "Apple TV"
        case "APPLE_WATCH": return "Apple Watch"
        case "VISION":      return "Apple Vision Pro"
        default:            return raw
        }
    }

    /// `pt_BR` → "Portuguese (Brazil)" in the app's language.
    static func locale(_ identifier: String) -> String {
        Locale.app.localizedString(forIdentifier: identifier) ?? identifier
    }

    static func percent(_ value: Int) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(.app))
    }

    static func connection(_ raw: String) -> String {
        switch raw.uppercased() {
        case "WIFI", "WI_FI":                      return String(localized: "Wi-Fi")
        case "MOBILE_DATA", "CELLULAR", "MOBILE":  return String(localized: "Cellular", comment: "TestFlight feedback: the device was on a cellular network.")
        case "WIRED", "ETHERNET":                  return String(localized: "Wired", comment: "TestFlight feedback: the device was on a wired network.")
        case "NONE", "OFFLINE":                    return String(localized: "No Connection", comment: "TestFlight feedback: the device had no network connection.")
        default:                                   return raw
        }
    }

    /// "48 GB of 256 GB" (free of total), or whichever is known.
    static func disk(_ feedback: BetaFeedbackModel) -> String? {
        let free = feedback.diskBytesAvailable.map(bytes)
        let total = feedback.diskBytesTotal.map(bytes)
        switch (free, total) {
        case let (free?, total?):
            return String(localized: "\(free) of \(total)", comment: "TestFlight feedback: free disk space of total, e.g. \"48 GB of 256 GB\".")
        case let (free?, nil):
            return free
        case let (nil, total?):
            return String(localized: "\(total) total", comment: "TestFlight feedback: total disk space when the free space is unknown.")
        default:
            return nil
        }
    }

    /// "Dec 9, 2026 at 5:33 PM" in the app's language.
    static func formatDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(.app))
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func screenSize(_ feedback: BetaFeedbackModel) -> String? {
        guard let width = feedback.screenWidthInPoints, let height = feedback.screenHeightInPoints else { return nil }
        return String(localized: "\(width) × \(height) pt", comment: "TestFlight feedback: screen size in points, e.g. \"393 × 852 pt\".")
    }

    /// "2h 14m": the largest two units.
    static func uptime(_ milliseconds: Int64) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = .app
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.maximumUnitCount = 2
        return formatter.string(from: TimeInterval(milliseconds) / 1_000) ?? "\(milliseconds / 1_000)s"
    }
}
