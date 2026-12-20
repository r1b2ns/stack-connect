import Foundation
import StackProtocols

// MARK: - Entry

/// How an onboarding was reached (`entry` of `onboarding_started`).
enum OnboardingEntry: String, CaseIterable, Sendable {
    /// A fresh install: no earlier onboarding left a trace.
    case firstLaunch = "first_launch"
    /// Settings › Delete All Accounts started the app over in this process.
    case reset = "reset"
    /// An earlier onboarding never ended (its `OnboardingSessionMarker` was
    /// still stored): the app was killed, crashed or swiped away during it.
    case resumed = "resumed"

    /// A stored marker wins (whatever happened before, that onboarding was
    /// left mid-way); otherwise a reset in this process; otherwise a first
    /// launch. A marker never survives a reset: Delete All Accounts wipes
    /// the preferences (`AppPreferencesWipePolicy` keeps no `onboarding.` key).
    static func resolve(hasStoredMarker: Bool, isAfterReset: Bool) -> OnboardingEntry {
        if hasStoredMarker { return .resumed }
        return isAfterReset ? .reset : .firstLaunch
    }
}

// MARK: - Marker

/// Where a running onboarding is, written to the preferences on every step
/// change, background and return, and removed when it completes. iOS gives
/// no callback when the app is swiped away or crashes: a marker still stored
/// at the next onboarding's start is the only trace of an abandon
/// (`onboarding_abandoned`).
///
/// Only a screen name and dates: nothing the user typed or picked.
struct OnboardingSessionMarker: Codable, Equatable, Sendable {
    /// The step shown, as its `AnalyticsScreen` raw value.
    var step: String
    var stepEnteredAt: Date
    var startedAt: Date
    /// The last moment the onboarding was known to be alive: a step change,
    /// the move to the background or the return from it. A kill in the
    /// foreground happens later, so durations measured up to it are a lower
    /// bound.
    var lastSeenAt: Date
    /// The app was in the background at `lastSeenAt`.
    var wasBackgrounded: Bool

    /// `onboarding_abandoned`, sent by the next onboarding at `now`.
    func abandonedEvent(now: Date) -> AnalyticsEvent {
        let stepDuration = max(lastSeenAt.timeIntervalSince(stepEnteredAt), 0)
        let totalDuration = max(lastSeenAt.timeIntervalSince(startedAt), 0)
        return .action(.onboardingAbandoned, on: nil, parameters: [
            AnalyticsParameterKey.lastStep: .string(step),
            AnalyticsParameterKey.lastStepDurationBucket: .string(AnalyticsDurationBucket(seconds: stepDuration).rawValue),
            AnalyticsParameterKey.totalDurationBucket: .string(AnalyticsDurationBucket(seconds: totalDuration).rawValue),
            AnalyticsParameterKey.stepDurationSeconds: .int(AnalyticsStepTiming.seconds(stepDuration)),
            AnalyticsParameterKey.totalDurationSeconds: .int(AnalyticsStepTiming.seconds(totalDuration)),
            AnalyticsParameterKey.wasBackgrounded: .bool(wasBackgrounded),
            AnalyticsParameterKey.sinceBucket: .string(AnalyticsAwayBucket(seconds: max(now.timeIntervalSince(lastSeenAt), 0)).rawValue)
        ])
    }
}

// MARK: - Store

/// Reads and writes the `OnboardingSessionMarker` (JSON in the preferences).
struct OnboardingSessionStore {

    /// Preference key of the marker. Wiped by Delete All Accounts (not in
    /// `AppPreferencesWipePolicy.keptKeys`), like `onboarding.profile`.
    static let storageKey = "onboarding.session"

    let preferences: KeyStorable

    func load() -> OnboardingSessionMarker? {
        guard let data = preferences.data(forKey: Self.storageKey) else { return nil }
        do {
            return try JSONDecoder().decode(OnboardingSessionMarker.self, from: data)
        } catch {
            // Unreadable: dropped, never reported.
            Log.print.error("[Onboarding] Unreadable session marker dropped: \(error.localizedDescription, privacy: .public)")
            clear()
            return nil
        }
    }

    func save(_ marker: OnboardingSessionMarker) {
        do {
            preferences.set(try JSONEncoder().encode(marker), forKey: Self.storageKey)
        } catch {
            Log.print.error("[Onboarding] Session marker not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clear() {
        preferences.removeObject(forKey: Self.storageKey)
    }
}

// MARK: - Imported backup

/// What a backup restored during the onboarding brought (plan
/// `full-backup.md` §7): the connect loops list its accounts under "From
/// backup", Projects says "Your projects are back", the profile starts on
/// the backup's role and the app lock step is left out when the backup
/// turned the lock on. Saved with the session (`onboarding.importedBackup`)
/// so a relaunch mid-onboarding keeps it; removed when the onboarding ends.
/// Ids only: no names, nothing from the file's content.
struct OnboardingImportedBackup: Codable, Equatable, Sendable {
    var accountIds: [String] = []
    var projectIds: [UUID] = []
    /// `OnboardingProfile` raw value from the backup's preferences.
    var profile: String?
    var turnedOnAppLock = false

    init(accountIds: [String] = [], projectIds: [UUID] = [], profile: String? = nil, turnedOnAppLock: Bool = false) {
        self.accountIds = accountIds
        self.projectIds = projectIds
        self.profile = profile
        self.turnedOnAppLock = turnedOnAppLock
    }

    /// What a restore's report adds to the onboarding.
    init(report: BackupImportReport) {
        accountIds = report.accounts.compactMap { $0.outcome == .imported ? $0.account?.id : nil }
        projectIds = report.importedProjectIds
        profile = report.restoredProfile
        turnedOnAppLock = report.turnedOnAppLock
    }

    /// A second restore in the same onboarding adds to the first.
    func merged(with other: OnboardingImportedBackup) -> OnboardingImportedBackup {
        OnboardingImportedBackup(
            accountIds: accountIds + other.accountIds.filter { !accountIds.contains($0) },
            projectIds: projectIds + other.projectIds.filter { !projectIds.contains($0) },
            profile: other.profile ?? profile,
            turnedOnAppLock: turnedOnAppLock || other.turnedOnAppLock
        )
    }

    var isEmpty: Bool { accountIds.isEmpty && projectIds.isEmpty && profile == nil && !turnedOnAppLock }
}

/// Reads and writes the `OnboardingImportedBackup` (JSON in the
/// preferences, wiped by Delete All Accounts like every `onboarding.` key).
struct OnboardingImportedBackupStore {

    static let storageKey = "onboarding.importedBackup"

    let preferences: KeyStorable

    func load() -> OnboardingImportedBackup? {
        guard let data = preferences.data(forKey: Self.storageKey) else { return nil }
        return try? JSONDecoder().decode(OnboardingImportedBackup.self, from: data)
    }

    func save(_ backup: OnboardingImportedBackup) {
        do {
            preferences.set(try JSONEncoder().encode(backup), forKey: Self.storageKey)
        } catch {
            Log.print.error("[Onboarding] Imported backup state not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clear() {
        preferences.removeObject(forKey: Self.storageKey)
    }
}
