import Foundation

// MARK: - App

/// A store app a repository delivers to (plan `today.md` §7): an App Store
/// app (TestFlight), a Google Play app (a track) or a Firebase app (App
/// Distribution). Linked to a repository by a project, or by the
/// suggestion engine's strong rule when the repository is in no project.
struct DeliveryApp: Codable, Hashable, Sendable {

    enum Store: String, Codable, Hashable, Sendable {
        case testFlight
        case googlePlay
        case appDistribution

        /// The `kind` analytics parameter.
        var analyticsValue: String {
            switch self {
            case .testFlight:      return "testflight"
            case .googlePlay:      return "google_play"
            case .appDistribution: return "app_distribution"
            }
        }
    }

    let store: Store
    let accountId: String
    /// App Store Connect app id, Google Play package name or Firebase App ID
    /// ("1:1234567890:ios:abc…").
    let appId: String
    /// The project link's nickname when it has one (one brand of a white
    /// label), else the app's name.
    var name: String
    var iconUrl: String?
    /// "IOS", "MAC_OS"… (App Store), "ANDROID", or `nil`.
    var platform: String?
    /// The Firebase project of an App Distribution app.
    var firebaseProjectId: String?

    /// Stable across loads: what build histories, the delivery memory and
    /// matches are keyed by.
    var key: String { Self.key(store: store, accountId: accountId, appId: appId) }

    static func key(store: Store, accountId: String, appId: String) -> String {
        switch store {
        case .testFlight:      return "asc.\(accountId).\(appId)"
        case .googlePlay:      return "play.\(accountId).\(appId)"
        case .appDistribution: return "fad.\(accountId).\(appId)"
        }
    }
}

// MARK: - Repository runs

/// One watched repository of one code host account, as the sync stored it.
struct DeliveryRepositoryRuns: Hashable, Sendable {
    let accountId: String
    let repository: CodeRepository
    let runs: [CodePipelineRun]
    /// Its activity events (pushes give the push stage its time).
    var events: [CodeActivityEvent] = []
}

// MARK: - Store build

/// A build of a store app, normalized for the correlator: when it reached
/// the store (a window: Google Play only says a versionCode was absent at
/// one sync and present at the next) and how it stands.
struct DeliveryStoreBuild: Codable, Hashable, Sendable {

    enum State: String, Codable, Hashable, Sendable {
        /// TestFlight processing.
        case processing
        /// Processed (TestFlight), on its track (Google Play), released (App
        /// Distribution).
        case ready
        /// TestFlight processing `FAILED` or `INVALID`.
        case failed
    }

    /// The store's id: App Store Connect build id, "<track>.<versionCode>",
    /// App Distribution release id.
    let id: String
    let appKey: String
    /// "3.6.0" (marketing version, versionName, displayVersion).
    var version: String?
    /// "2041" (build number, versionCode, buildVersion).
    var buildNumber: String?
    /// The earliest the build can have reached the store.
    var earliest: Date
    /// The latest it can have reached the store (TestFlight's `uploadedDate`
    /// and App Distribution's `createTime` are exact: both dates are equal).
    var latest: Date
    var state: State
    /// When processing ended, when a sync saw it (TestFlight); `nil` when
    /// first seen processed.
    var processedAt: Date?
    /// The Google Play track.
    var track: String?
    /// The release's console page (App Distribution).
    var consoleURL: URL?

    /// When the build became available: processed (TestFlight), else when it
    /// reached the store.
    var readyAt: Date { processedAt ?? latest }
}

// MARK: - Target

/// A store build matched to a CI run: where one delivery landed. A white
/// label run has several.
struct DeliveryTarget: Hashable, Sendable {
    let app: DeliveryApp
    let build: DeliveryStoreBuild

    var store: DeliveryApp.Store { app.store }

    /// "3.6.0 (2041)", or whichever part is known.
    var versionLabel: String? {
        switch (build.version, build.buildNumber) {
        case let (version?, number?): return "\(version) (\(number))"
        case let (version?, nil):     return version
        case let (nil, number?):      return number
        case (nil, nil):              return nil
        }
    }
}

// MARK: - State and stages

enum DeliveryState: String, Codable, Hashable, Sendable {
    /// CI queued or running.
    case running
    /// CI done; the build hasn't appeared in the store yet (grace window).
    case waitingForStore
    /// TestFlight processing.
    case processing
    /// Processed / on its track / released.
    case ready
    /// CI failed, or TestFlight processing failed.
    case failed

    var isInProgress: Bool {
        switch self {
        case .running, .waitingForStore, .processing: return true
        case .ready, .failed:                         return false
        }
    }

    /// The `state` analytics parameter and the card kind's suffix.
    var analyticsValue: String {
        switch self {
        case .running:         return "running"
        case .waitingForStore: return "waiting"
        case .processing:      return "processing"
        case .ready:           return "ready"
        case .failed:          return "failed"
        }
    }
}

/// The five stages of a delivery, in order (the card's strip, the tracker's
/// timeline).
enum DeliveryStageKind: String, CaseIterable, Codable, Hashable, Sendable {
    case push
    case ci
    case upload
    case processing
    case ready
}

enum DeliveryStageStatus: String, Codable, Hashable, Sendable {
    case done
    case current
    case failed
    case notStarted
    /// Not part of this delivery (no processing on Google Play or App
    /// Distribution).
    case skipped
}

struct DeliveryStage: Hashable, Sendable {
    let kind: DeliveryStageKind
    var status: DeliveryStageStatus
    var startedAt: Date?
    var endedAt: Date?
}

/// How the repository was linked to the apps (the tracker's footnote).
enum DeliveryLinkKind: Hashable, Sendable {
    /// Both are in this project.
    case project(name: String)
    /// No project: the repository is named like the app's bundle ID /
    /// package name.
    case strongMatch
}

// MARK: - Delivery

/// One CI run followed until its build reaches a store or the run fails
/// (plan `today.md` §7). Built by `DeliveryCorrelator` from stored data;
/// never stored itself.
struct Delivery: Identifiable, Hashable, Sendable {
    /// "<accountId>.<repositoryId>.<runId>".
    let id: String
    let accountId: String
    let repository: CodeRepository
    let run: CodePipelineRun
    /// The apps the repository delivers to (the card names them before a
    /// build matched).
    let apps: [DeliveryApp]
    let link: DeliveryLinkKind
    /// Matched store builds, by app name.
    var targets: [DeliveryTarget]
    var state: DeliveryState
    /// Always the five stages, in order.
    var stages: [DeliveryStage]
    /// When it ended (ready or failed); `nil` while in progress.
    var endedAt: Date?

    static func id(accountId: String, repositoryId: String, runId: String) -> String {
        "\(accountId).\(repositoryId).\(runId)"
    }

    /// The stage the delivery is at: the failed one, the current one, or
    /// Ready once done.
    var currentStage: DeliveryStage? {
        stages.first { $0.status == .failed } ?? stages.first { $0.status == .current }
            ?? (state == .ready ? stages.first { $0.kind == .ready } : nil)
    }

    func stage(_ kind: DeliveryStageKind) -> DeliveryStage? {
        stages.first { $0.kind == kind }
    }

    /// The store the delivery goes to: its targets', else its apps' when
    /// they all share one; `nil` when mixed.
    var store: DeliveryApp.Store? {
        let stores = Set((targets.isEmpty ? apps.map(\.store) : targets.map(\.store)))
        return stores.count == 1 ? stores.first : nil
    }

    /// When the CI run started (every delivery has one).
    var startedAt: Date { run.startedAt ?? .distantPast }

    /// Push to end, or to `now` while in progress.
    func totalDuration(now: Date) -> TimeInterval {
        let start = stage(.push)?.startedAt ?? startedAt
        return max(0, (endedAt ?? now).timeIntervalSince(start))
    }
}
