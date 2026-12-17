import Foundation

/// The staged rollouts of one Google Play app as the background sync last
/// read them (`googleplay-rollout-snapshot.{accountId}.{packageName}`), the
/// baseline of the next read's rollout alerts. Written only while the
/// account's "Release and rollout alerts" is ON; removed when it is turned
/// off and by `AccountCascadeDeleter` with the account.
struct GooglePlayRolloutSnapshot: GooglePlayAppScopedCache, Equatable {
    static let keyPrefix = "googleplay-rollout-snapshot"

    let accountId: String
    let packageName: String
    /// When the tracks were read.
    var checkedAt: Date
    /// The published releases of the release summaries at that read: a new
    /// one (maybe a new staged rollout) asks for a read again.
    var publishedReleaseIds: [String]
    var releases: [GooglePlayRolloutRelease]

    /// A release of the snapshot is in a staged rollout (in progress or
    /// halted): its percentage can change without the summaries showing it.
    var hasStagedRollout: Bool {
        releases.contains { $0.status == .inProgress || $0.status == .halted }
    }
}

/// One release of a track, as far as its rollout goes.
struct GooglePlayRolloutRelease: Codable, Hashable, Sendable {
    let track: String
    let versionCodes: [String]
    var name: String?
    var status: GooglePlayReleaseStatus
    /// Staged-rollout fraction in `(0, 1)` while in progress or halted.
    var userFraction: Double?

    init(track: String, versionCodes: [String], name: String?, status: GooglePlayReleaseStatus, userFraction: Double?) {
        self.track = track
        self.versionCodes = versionCodes.sorted()
        self.name = name
        self.status = status
        self.userFraction = userFraction
    }

    init(track: String, release: GooglePlayReleaseModel) {
        self.init(track: track, versionCodes: release.versionCodes, name: release.name, status: release.status,
                  userFraction: release.userFraction)
    }

    var releaseKey: GooglePlayReleaseKey {
        GooglePlayReleaseKey(track: track, versionCodes: versionCodes)
    }

    var shortName: String {
        GooglePlayReleaseNaming.shortName(name: name, versionCodes: versionCodes)
    }

    /// Every release of `tracks`.
    static func releases(of tracks: [GooglePlayTrackModel]) -> [GooglePlayRolloutRelease] {
        tracks.flatMap { track in track.releases.map { GooglePlayRolloutRelease(track: track.track, release: $0) } }
    }
}

// MARK: - Rules

/// When the background sync reads an app's tracks for its rollouts, and what
/// changed between two reads. Pure, so the rules are unit-tested.
///
/// The rollout percentage only exists in the edit-based track read
/// (`edits.tracks.list`): every read opens a Play edit, reads and deletes it,
/// which cancels an edit the same service account has open for the app
/// elsewhere (a CI upload). So reads are kept to the apps that may have a
/// rollout to follow (`shouldRead`).
enum GooglePlayRolloutRules {

    /// An app's tracks are read at most this often.
    static let minimumReadInterval: TimeInterval = 30 * 60
    /// Apps whose tracks one run reads at most.
    static let maxReadsPerRun = 10
    /// Track reads in flight at once.
    static let maxConcurrentReads = 2

    /// The published releases of `summaries`, as stable ids.
    static func publishedReleaseIds(of summaries: [GooglePlayReleaseSummaryModel]) -> [String] {
        Set(summaries.filter { $0.lifecycleState == .published }.map { id(of: $0.releaseKey) }).sorted()
    }

    /// Whether to read the app's tracks now:
    /// - never without a published release in the summaries (a staged
    ///   rollout is a published release; nothing to follow otherwise);
    /// - never within `minimumReadInterval` of the last read;
    /// - the first time (the baseline, never notified);
    /// - while the last read had a rollout in progress or halted;
    /// - when the published releases changed since the last read (a new
    ///   one may be a staged rollout).
    static func shouldRead(snapshot: GooglePlayRolloutSnapshot?, summaries: [GooglePlayReleaseSummaryModel], at date: Date) -> Bool {
        let published = publishedReleaseIds(of: summaries)
        guard !published.isEmpty else { return false }
        guard let snapshot else { return true }
        let age = date.timeIntervalSince(snapshot.checkedAt)
        if age >= 0 && age < minimumReadInterval { return false }
        return snapshot.hasStagedRollout || snapshot.publishedReleaseIds != published
    }

    /// The rollout changes from `previous` to `current`, matched by release
    /// (track + version codes): percentage changed, halted, resumed,
    /// completed. Releases new to `current` are left to the new-release
    /// alert. A first read (`previous == nil`) is a baseline: nothing.
    static func alerts(
        from previous: GooglePlayRolloutSnapshot?,
        to current: [GooglePlayRolloutRelease],
        app: GooglePlayAppItem,
        accountId: String
    ) -> [GooglePlayReleaseAlert] {
        guard let previous else { return [] }
        let before = Dictionary(previous.releases.map { ($0.releaseKey, $0) }, uniquingKeysWith: { first, _ in first })
        return current.compactMap { release in
            guard let old = before[release.releaseKey], let kind = change(from: old, to: release) else { return nil }
            return GooglePlayReleaseAlert(
                accountId: accountId,
                packageName: app.packageName,
                appName: app.displayName,
                track: release.track,
                releaseName: release.shortName,
                kind: kind
            )
        }
    }

    /// The rollout change of one release, `nil` when there is none.
    static func change(from old: GooglePlayRolloutRelease, to new: GooglePlayRolloutRelease) -> GooglePlayReleaseAlert.Kind? {
        switch (old.status, new.status) {
        case (.inProgress, .inProgress):
            guard let from = old.userFraction, let to = new.userFraction, !isSameFraction(from, to) else { return nil }
            return .rolloutChanged(from: from, to: to)
        case (.inProgress, .halted):
            return .rolloutHalted(fraction: new.userFraction ?? old.userFraction)
        case (.halted, .inProgress):
            return .rolloutResumed(fraction: new.userFraction ?? old.userFraction)
        case (.inProgress, .completed), (.halted, .completed):
            return .rolloutCompleted
        default:
            return nil
        }
    }

    private static func isSameFraction(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < 0.000_1
    }

    private static func id(of key: GooglePlayReleaseKey) -> String {
        "\(key.track)|\(key.versionCodes.joined(separator: ","))"
    }
}
