import Foundation
import StackCoreRust

// MARK: - Kind

/// The two kinds of TestFlight tester feedback, like the "Crashes" and
/// "Screenshots" entries of App Store Connect's TestFlight sidebar.
enum BetaFeedbackKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// A crash the tester chose to report, with an optional comment and crash log.
    case crash
    /// A screenshot (one or more) the tester shared with a comment.
    case screenshot

    /// The entry on TestFlight and the title of the list.
    var title: String {
        switch self {
        case .crash:      return String(localized: "Crash Feedback", comment: "TestFlight: the entry and screen title listing crash reports sent by testers.")
        case .screenshot: return String(localized: "Screenshot Feedback", comment: "TestFlight: the entry and screen title listing screenshots sent by testers.")
        }
    }

    var icon: String {
        switch self {
        case .crash:      return "exclamationmark.triangle.fill"
        case .screenshot: return "camera.viewfinder"
        }
    }
}

// MARK: - Screenshot

/// One screenshot of a screenshot feedback. `url` is a pre-signed image URL
/// that stops working at `expirationDate`; it is loaded as a plain URL,
/// never with the account's credentials.
struct BetaFeedbackScreenshotModel: Codable, Hashable, Identifiable, Sendable {
    let url: String
    let width: Int?
    let height: Int?
    let expirationDate: Date?

    var id: String { url }

    /// Whether the signed URL is past its expiration (it then has to be
    /// fetched again with the feedback).
    func isExpired(now: Date = Date()) -> Bool {
        guard let expirationDate else { return false }
        return expirationDate <= now
    }
}

// MARK: - Feedback

/// A TestFlight tester feedback (a crash report or a screenshot), as the
/// screens show it. Built from the Rust core's `BetaFeedbackInfo`.
/// Codable: Today's TestFlight snapshot keeps the latest ones (Now's Beta
/// feedback widget).
struct BetaFeedbackModel: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let kind: BetaFeedbackKind
    let createdDate: Date?
    let comment: String?
    let email: String?
    let testerFirstName: String?
    let testerLastName: String?
    let deviceModel: String?
    let osVersion: String?
    let deviceFamily: String?
    let devicePlatform: String?
    let appPlatform: String?
    let locale: String?
    let timeZone: String?
    let architecture: String?
    let connectionType: String?
    let pairedAppleWatch: String?
    let batteryPercentage: Int?
    let appUptimeInMilliseconds: Int64?
    let diskBytesAvailable: Int64?
    let diskBytesTotal: Int64?
    let screenWidthInPoints: Int?
    let screenHeightInPoints: Int?
    let buildBundleId: String?
    let buildId: String?
    /// The build number ("1232"); the marketing version is not available.
    let buildNumber: String?
    let buildUploadedDate: Date?
    /// Empty for crash feedback.
    var screenshots: [BetaFeedbackScreenshotModel] = []

    // MARK: Display

    /// "Jane Appleseed", else the email, else "Anonymous Tester".
    var testerDisplayName: String {
        let name = [testerFirstName, testerLastName]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !name.isEmpty { return name }
        if let email, !email.isEmpty { return email }
        return String(localized: "Anonymous Tester", comment: "TestFlight feedback: the tester's name when the feedback has neither a name nor an email.")
    }

    /// "iPhone 16 Pro · iOS 18.2" (whichever parts are known), or `nil`.
    var deviceSummary: String? {
        let os = osVersion.map { version in
            devicePlatform.map { "\(Self.platformName($0)) \(version)" } ?? version
        }
        let parts = [deviceModel, os].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The comment without surrounding whitespace, or `nil` when empty.
    var trimmedComment: String? {
        guard let comment = comment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty else { return nil }
        return comment
    }

    var firstScreenshot: BetaFeedbackScreenshotModel? { screenshots.first }

    /// Whether any screenshot URL is past its expiration.
    func hasExpiredScreenshots(now: Date = Date()) -> Bool {
        screenshots.contains { $0.isExpired(now: now) }
    }

    /// The texts the list search matches: tester, comment, device, build.
    var searchableFields: [String?] {
        [testerDisplayName, email, comment, deviceModel, osVersion, buildNumber]
    }

    /// `IOS` → "iOS", `MAC_OS` → "macOS"…; unknown values are returned as is.
    static func platformName(_ raw: String) -> String {
        switch raw.uppercased() {
        case "IOS":       return "iOS"
        case "IPADOS":    return "iPadOS"
        case "MAC_OS", "MACOS": return "macOS"
        case "TV_OS", "TVOS":   return "tvOS"
        case "WATCH_OS", "WATCHOS": return "watchOS"
        case "VISION_OS", "VISIONOS": return "visionOS"
        default:          return raw
        }
    }

    // MARK: Errors

    /// Whether `error` means App Store Connect does not offer tester feedback
    /// to this account (the provider lacks the capability, or the endpoint
    /// answers 404, as it may for an Apple ID session), shown as a friendly
    /// "unavailable" state instead of a generic error.
    static func isUnavailableError(_ error: Error) -> Bool {
        guard let error = error as? StackError else { return false }
        switch error {
        case .Unsupported:
            return true
        case .Http(let status, _):
            return status == 404
        default:
            return false
        }
    }
}
