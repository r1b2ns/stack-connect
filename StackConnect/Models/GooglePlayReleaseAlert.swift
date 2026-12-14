import Foundation

// MARK: - Mode

/// What the background sync tells about one Google Play account's releases.
/// Google Play has no webhook for releases, so these are local notifications
/// of the background (lightweight) sync, like new reviews.
enum GooglePlayReleaseAlertsMode: Sendable, Equatable {
    /// Flag `ciLiveActivity` OFF (no Settings › Push › Google Play): only the
    /// lifecycle changes of known releases, as `SyncChange.StatusChange`s in
    /// the grouped status notification, as before release alerts existed.
    case legacy
    /// "Release and rollout alerts" ON: new releases, lifecycle changes and
    /// staged rollout changes, as `GooglePlayReleaseAlert`s in their own
    /// grouped notification.
    case on
    /// "Release and rollout alerts" OFF: nothing is notified, and the
    /// rollout reads are skipped.
    case off

    /// The account's mode: `legacy` while `ciLiveActivity` is OFF, else its
    /// toggle (ON by default).
    static func resolve(isGated: Bool, isToggleOn: Bool) -> GooglePlayReleaseAlertsMode {
        guard isGated else { return .legacy }
        return isToggleOn ? .on : .off
    }
}

// MARK: - Alert

/// One release or rollout change of a Google Play app, found by the
/// background sync (`GooglePlayAccountSync`).
struct GooglePlayReleaseAlert: Hashable, Sendable {

    enum Kind: Hashable, Sendable {
        /// A release that was not on the track at the previous sync.
        case newRelease
        /// A known release whose review / publishing state changed.
        case lifecycle(GooglePlayReleaseLifecycleState)
        /// A staged rollout's percentage changed (fractions in `(0, 1)`).
        case rolloutChanged(from: Double, to: Double)
        /// A staged rollout was halted, at `fraction` when known.
        case rolloutHalted(fraction: Double?)
        /// A halted rollout was resumed, at `fraction` when known.
        case rolloutResumed(fraction: Double?)
        /// A staged rollout reached every user.
        case rolloutCompleted
    }

    let accountId: String
    let packageName: String
    let appName: String
    /// Raw track name (`production`, `beta`, …).
    let track: String
    /// The release's short name ("4.2.0").
    let releaseName: String
    let kind: Kind

    var trackName: String {
        GooglePlayTrackKind(track: track).displayName
    }

    /// The notification line, e.g. "Production: 4.2.0 in review",
    /// "Production rollout 10% → 50%: 4.2.0".
    var text: String {
        let track = trackName
        let name = releaseName
        switch kind {
        case .newRelease:
            return String(localized: "New release on \(track): \(name)",
                          comment: "Google Play release alert: a release appeared on a track. 1: track name (e.g. Production), 2: release name (e.g. 4.2.0).")
        case .lifecycle(let state):
            switch state {
            case .inReview:
                return String(localized: "\(track): \(name) in review",
                              comment: "Google Play release alert: the release was sent for review. 1: track name, 2: release name.")
            case .approvedNotPublished:
                return String(localized: "\(track): \(name) approved",
                              comment: "Google Play release alert: the release was approved and waits to be published (managed publishing). 1: track name, 2: release name.")
            case .notApproved:
                return String(localized: "\(track): \(name) not approved",
                              comment: "Google Play release alert: Google rejected the release. 1: track name, 2: release name.")
            case .published:
                return String(localized: "\(track): \(name) published",
                              comment: "Google Play release alert: the release is published. 1: track name, 2: release name.")
            case .draft:
                return String(localized: "\(track): \(name) is a draft again",
                              comment: "Google Play release alert: the release went back to draft. 1: track name, 2: release name.")
            case .notSentForReview:
                return String(localized: "\(track): \(name) not sent for review",
                              comment: "Google Play release alert: the release is ready but not sent for review. 1: track name, 2: release name.")
            case .unknown:
                return String(localized: "\(track): \(name) changed status",
                              comment: "Google Play release alert: the release moved to a state the app doesn't know. 1: track name, 2: release name.")
            }
        case let .rolloutChanged(from, to):
            let old = Self.percent(from)
            let new = Self.percent(to)
            return String(localized: "\(track) rollout \(old) → \(new): \(name)",
                          comment: "Google Play release alert: a staged rollout's percentage changed. 1: track name, 2: old percentage (10%), 3: new percentage (50%), 4: release name.")
        case .rolloutHalted(let fraction):
            if let fraction {
                let percent = Self.percent(fraction)
                return String(localized: "\(track) rollout halted at \(percent): \(name)",
                              comment: "Google Play release alert: a staged rollout was halted. 1: track name, 2: percentage (20%), 3: release name.")
            }
            return String(localized: "\(track) rollout halted: \(name)",
                          comment: "Google Play release alert: a staged rollout was halted. 1: track name, 2: release name.")
        case .rolloutResumed(let fraction):
            if let fraction {
                let percent = Self.percent(fraction)
                return String(localized: "\(track) rollout resumed at \(percent): \(name)",
                              comment: "Google Play release alert: a halted staged rollout was resumed. 1: track name, 2: percentage (20%), 3: release name.")
            }
            return String(localized: "\(track) rollout resumed: \(name)",
                          comment: "Google Play release alert: a halted staged rollout was resumed. 1: track name, 2: release name.")
        case .rolloutCompleted:
            return String(localized: "\(track) rollout completed: \(name)",
                          comment: "Google Play release alert: a staged rollout reached 100% of users. 1: track name, 2: release name.")
        }
    }

    /// "10%", "0.5%" (a fraction in `[0, 1]`).
    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0...1)))
    }
}

// MARK: - Release summaries diffs

/// What changed between two release-summary reads of one app (edit-free
/// `tracks.releases.list`). Pure, so the rules are unit-tested.
enum GooglePlayReleaseAlertDiff {

    /// Releases (track + version codes) in `current` that were not in
    /// `previous`. A first read (`previous == nil`) is a baseline: nothing.
    static func newReleases(
        from previous: [GooglePlayReleaseSummaryModel]?,
        to current: [GooglePlayReleaseSummaryModel],
        app: GooglePlayAppItem,
        accountId: String
    ) -> [GooglePlayReleaseAlert] {
        guard let previous else { return [] }
        let known = Set(previous.map(\.releaseKey))
        var seen = Set<GooglePlayReleaseKey>()
        return current.compactMap { summary in
            guard !known.contains(summary.releaseKey), seen.insert(summary.releaseKey).inserted else { return nil }
            return alert(summary, kind: .newRelease, app: app, accountId: accountId)
        }
    }

    /// Releases present in both reads whose lifecycle state differs.
    static func lifecycleChanges(
        from previous: [GooglePlayReleaseSummaryModel]?,
        to current: [GooglePlayReleaseSummaryModel],
        app: GooglePlayAppItem,
        accountId: String
    ) -> [GooglePlayReleaseAlert] {
        guard let previous else { return [] }
        let before = Dictionary(previous.map { ($0.releaseKey, $0.lifecycleState) }, uniquingKeysWith: { first, _ in first })
        return current.compactMap { summary in
            guard let old = before[summary.releaseKey], old != summary.lifecycleState else { return nil }
            return alert(summary, kind: .lifecycle(summary.lifecycleState), app: app, accountId: accountId)
        }
    }

    private static func alert(
        _ summary: GooglePlayReleaseSummaryModel,
        kind: GooglePlayReleaseAlert.Kind,
        app: GooglePlayAppItem,
        accountId: String
    ) -> GooglePlayReleaseAlert {
        GooglePlayReleaseAlert(
            accountId: accountId,
            packageName: app.packageName,
            appName: app.displayName,
            track: summary.track,
            releaseName: summary.shortName,
            kind: kind
        )
    }
}
