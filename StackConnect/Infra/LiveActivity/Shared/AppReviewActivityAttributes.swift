import ActivityKit
import Foundation

// Compiled into BOTH the app and the widget extension (project.yml lists
// this file in the extension's sources), like `CIRunActivityAttributes`: the
// StackConnect relay starts, updates and ends the activity over APNs push
// (it encodes this type as JSON, a shared contract:
// `AppReviewActivityPayloadTests`), the extension draws it
// (`AppReviewLiveActivity`). Keep it free of app types.

/// A Live Activity that follows one App Store version through App Review
/// (plan `push-subscription.md`, "Phase 4 contract"): Waiting for Review →
/// In Review → Approved / Rejected / Ready for Distribution, on the lock
/// screen and in the Dynamic Island (flag `ciLiveActivity`). Started
/// (push-to-start, its own token), updated and ended only by the relay, fed
/// by the App Store Connect webhooks of the apps turned on in Settings ›
/// Push › App Store Connect. The attributes carry ids only (the relay never
/// learns an app's name, D3): the widget reads the app's name, icon and
/// version string from the App Group (`AppStoreHookDirectory`, by `hookId`
/// and `versionId`). Dates in the JSON are seconds since 2001-01-01
/// (ActivityKit decodes with a default `JSONDecoder`).
struct AppReviewActivityAttributes: ActivityAttributes {

    /// Where the version is in App Review, folded for the lock screen.
    enum Phase: String, Codable, Hashable, Sendable, CaseIterable {
        /// `WAITING_FOR_REVIEW`.
        case waiting
        /// `IN_REVIEW`.
        case inReview
        /// Approved, waiting for a release (`ACCEPTED`,
        /// `PENDING_DEVELOPER_RELEASE`, `PENDING_APPLE_RELEASE`,
        /// `PROCESSING_FOR_DISTRIBUTION`).
        case approved
        /// `REJECTED`, `METADATA_REJECTED`, `INVALID_BINARY`.
        case rejected
        /// `READY_FOR_DISTRIBUTION`, `READY_FOR_SALE`.
        case ready

        /// The review is over: the activity shows its final state (the
        /// relay ends it). Approved is not: the relay updates the activity
        /// through the release (waiting for release, releasing) and ends it
        /// once the version is ready.
        var isFinal: Bool {
            switch self {
            case .waiting, .inReview, .approved: return false
            case .rejected, .ready: return true
            }
        }

        /// A phase a newer relay adds decodes as `.inReview` rather than
        /// failing the whole update.
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Phase(rawValue: raw) ?? .inReview
        }
    }

    /// What changes while the review goes on.
    struct ContentState: Codable, Hashable, Sendable {
        /// The raw App Store state ("IN_REVIEW").
        var state: String
        var phase: Phase
        /// When the version entered this phase (elapsed time counts from
        /// here).
        var since: Date
        /// When the relay wrote this state.
        var updatedAt: Date

        var isFinal: Bool { phase.isFinal }
    }

    /// "<hookId>|<versionId>": one activity per version.
    let activityKey: String
    /// The relay's hook id of the app (`AppStoreHookDirectory`).
    let hookId: String
    /// The App Store version id.
    let versionId: String

    static func activityKey(hookId: String, versionId: String) -> String {
        "\(hookId)|\(versionId)"
    }
}
