import Foundation

// Compiled into the app (its tests) and the Notification Service Extension
// (project.yml): what an App Store Connect alert push says once the hook id
// is resolved on the device (plan `realtime-push-alerts.md` D3). Pure: no
// I/O, no UserNotifications. Keep it free of app types (`DeepLink` is
// compiled into the extension too).

/// The `sc` part of a relay App Store Connect push (plan
/// `push-subscription.md`, "Phase 4 contract"): `{v:1, kind, host:
/// "appStoreConnect", hookId, event, oldValue?, newValue?, resourceType,
/// resourceId}`.
struct AppStoreAlertPayload: Equatable, Sendable {

    static let host = "appStoreConnect"

    /// The alert category (`app_version_status`, `build_processing`,
    /// `testflight_review`, `testflight_feedback`, `test`).
    let kind: String?
    let hookId: String
    /// `data.type` of the App Store Connect delivery
    /// ("appStoreVersionAppVersionStateUpdated").
    let event: String?
    let oldValue: String?
    let newValue: String?
    let resourceType: String?
    let resourceId: String?

    init(kind: String? = nil, hookId: String, event: String? = nil, oldValue: String? = nil, newValue: String? = nil,
         resourceType: String? = nil, resourceId: String? = nil) {
        self.kind = kind
        self.hookId = hookId
        self.event = event
        self.oldValue = oldValue
        self.newValue = newValue
        self.resourceType = resourceType
        self.resourceId = resourceId
    }

    /// `nil` unless `userInfo["sc"]` is an App Store Connect push with a
    /// hook id (GitHub alerts and local notifications pass through).
    init?(userInfo: [AnyHashable: Any]) {
        guard let sc = userInfo["sc"] as? [String: Any], sc["host"] as? String == Self.host,
              let hookId = sc["hookId"] as? String, !hookId.isEmpty else { return nil }
        self.init(kind: sc["kind"] as? String, hookId: hookId, event: sc["event"] as? String,
                  oldValue: sc["oldValue"] as? String, newValue: sc["newValue"] as? String,
                  resourceType: sc["resourceType"] as? String, resourceId: sc["resourceId"] as? String)
    }

    /// What the event is about, from `event` (else `kind`).
    var eventKind: AppStoreAlertEventKind {
        switch event {
        case "appStoreVersionAppVersionStateUpdated":   return .appVersionState
        case "buildUploadStateUpdated":                 return .buildUpload
        case "buildBetaDetailExternalBuildStateUpdated": return .testFlightReview
        case "betaFeedbackScreenshotSubmissionCreated": return .feedbackScreenshot
        case "betaFeedbackCrashSubmissionCreated":      return .feedbackCrash
        case "webhookPingCreated":                      return .test
        default:
            switch kind {
            case "app_version_status":  return .appVersionState
            case "build_processing":    return .buildUpload
            case "testflight_review":   return .testFlightReview
            case "testflight_feedback": return .feedbackScreenshot
            case "test":                return .test
            default:                    return .unknown
            }
        }
    }
}

enum AppStoreAlertEventKind: Equatable, Sendable {
    case appVersionState
    case buildUpload
    case testFlightReview
    case feedbackScreenshot
    case feedbackCrash
    /// App Store Connect's test event ("Send Test" in Settings › Push ›
    /// App Store Connect, `webhookPingCreated`).
    case test
    case unknown
}

/// The rewritten notification.
struct AppStoreAlertText: Equatable, Sendable {
    let title: String
    let body: String
    /// `DeepLink.app(accountId:appId:)`.
    let deepLink: URL
}

enum AppStoreAlertContent {

    /// The title and body for `payload` once its hook resolved to `entry`;
    /// `nil` (keep the relay's generic text) when the hook is unknown on
    /// this device or the event can't be worded.
    static func resolve(_ payload: AppStoreAlertPayload, entry: AppStoreHookEntry?) -> AppStoreAlertText? {
        guard let entry, let body = body(for: payload, entry: entry) else { return nil }
        let title = entry.appName.isEmpty ? String(localized: "App Store Connect", comment: "Title of an App Store Connect push when the app's name is unknown.") : entry.appName
        return AppStoreAlertText(title: title, body: body,
                                 deepLink: DeepLink.app(accountId: entry.accountId, appId: entry.appId).url)
    }

    /// `userInfo` with `sc.deepLink` (what a tap opens,
    /// `NotificationResponseRouter`) and `deeplink` set to `url`.
    static func userInfo(_ userInfo: [AnyHashable: Any], deepLink url: URL) -> [AnyHashable: Any] {
        var updated = userInfo
        var sc = (userInfo["sc"] as? [String: Any]) ?? [:]
        sc["deepLink"] = url.absoluteString
        updated["sc"] = sc
        updated["deeplink"] = url.absoluteString
        return updated
    }

    // MARK: - Body

    static func body(for payload: AppStoreAlertPayload, entry: AppStoreHookEntry) -> String? {
        switch payload.eventKind {
        case .appVersionState:
            guard let raw = payload.newValue else { return nil }
            let state = appVersionStateName(raw)
            if let versionId = payload.resourceId, let version = entry.versions[versionId], !version.isEmpty {
                return String(localized: "Version \(version) is now \(state)",
                              comment: "App Store Connect push body: an app version changed status. First placeholder: version string (2.4.0); second: the status (Waiting for Review).")
            }
            return String(localized: "An app version is now \(state)",
                          comment: "App Store Connect push body: an app version changed status. The placeholder is the status (Waiting for Review).")
        case .buildUpload:
            switch payload.newValue {
            case "COMPLETE":
                return String(localized: "A build finished processing", comment: "App Store Connect push body: an uploaded build finished processing.")
            case "FAILED":
                return String(localized: "A build failed processing", comment: "App Store Connect push body: an uploaded build failed processing.")
            default:
                return nil
            }
        case .testFlightReview:
            guard let raw = payload.newValue else { return nil }
            return String(localized: "TestFlight review: \(testFlightStateName(raw))",
                          comment: "App Store Connect push body: the TestFlight beta review of a build changed. The placeholder is the state (Approved).")
        case .feedbackScreenshot:
            return String(localized: "New TestFlight feedback", comment: "App Store Connect push body: a tester sent screenshot feedback.")
        case .feedbackCrash:
            return String(localized: "New TestFlight crash report", comment: "App Store Connect push body: a tester sent a crash report.")
        case .test:
            return String(localized: "Test alert: alerts for this app are working",
                          comment: "App Store Connect push body: App Store Connect's test event (Send Test in Settings › Push › App Store Connect) reached this device.")
        case .unknown:
            return nil
        }
    }

    // MARK: - State names

    /// The human name of an App Store version state (`appVersionState`, and
    /// the older `appStoreState` names). Unknown states are prettified
    /// ("SOME_STATE" → "Some State").
    static func appVersionStateName(_ raw: String) -> String {
        switch raw {
        case "ACCEPTED":                    return String(localized: "Accepted")
        case "DEVELOPER_REJECTED":          return String(localized: "Developer Rejected")
        case "IN_REVIEW":                   return String(localized: "In Review")
        case "INVALID_BINARY":              return String(localized: "Invalid Binary")
        case "METADATA_REJECTED":           return String(localized: "Metadata Rejected")
        case "PENDING_APPLE_RELEASE":       return String(localized: "Pending Apple Release")
        case "PENDING_DEVELOPER_RELEASE":   return String(localized: "Pending Developer Release")
        case "PREPARE_FOR_SUBMISSION":      return String(localized: "Prepare for Submission")
        case "PROCESSING_FOR_DISTRIBUTION": return String(localized: "Processing for Distribution", comment: "App Store version status: Apple is processing the approved version for distribution.")
        case "PROCESSING_FOR_APP_STORE":    return String(localized: "Processing for App Store")
        case "READY_FOR_DISTRIBUTION":      return String(localized: "Ready for Distribution", comment: "App Store version status: the version is live (or ready to go live) on the App Store.")
        case "READY_FOR_SALE":              return String(localized: "Ready for Sale")
        case "READY_FOR_REVIEW":            return String(localized: "Ready for Review")
        case "REJECTED":                    return String(localized: "Rejected")
        case "REPLACED_WITH_NEW_VERSION":   return String(localized: "Replaced with New Version")
        case "WAITING_FOR_EXPORT_COMPLIANCE": return String(localized: "Waiting for Export Compliance")
        case "WAITING_FOR_REVIEW":          return String(localized: "Waiting for Review")
        default:                            return prettified(raw)
        }
    }

    /// The human name of a build's external TestFlight state.
    static func testFlightStateName(_ raw: String) -> String {
        switch raw {
        case "WAITING_FOR_BETA_REVIEW":
            return String(localized: "Waiting for Review")
        case "IN_BETA_REVIEW":
            return String(localized: "In Review")
        case "BETA_APPROVED":
            return String(localized: "Approved", comment: "TestFlight beta review result: the build was approved for external testing.")
        case "BETA_REJECTED":
            return String(localized: "Rejected")
        case "READY_FOR_BETA_TESTING", "IN_BETA_TESTING":
            return String(localized: "Ready for Testing", comment: "TestFlight state: the build can be tested by external testers.")
        case "READY_FOR_BETA_SUBMISSION":
            return String(localized: "Ready to Submit", comment: "TestFlight state: the build can be submitted to the beta review.")
        case "EXPIRED":
            return String(localized: "Expired", comment: "TestFlight state: the build expired.")
        default:
            return prettified(raw)
        }
    }

    /// "SOME_STATE" → "Some State".
    static func prettified(_ raw: String) -> String {
        raw.split(separator: "_").map { $0.lowercased().capitalized }.joined(separator: " ")
    }
}
