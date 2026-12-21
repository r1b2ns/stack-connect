import Foundation

/// Lightweight, reversible feature-flag registry for the app.
///
/// This is the first flag-based gate in the project, introduced to support the
/// gradual ("strangler-fig") migration of App Store Connect access to the shared
/// Rust core. Flags are read from `UserDefaults` so they can be toggled at runtime
/// (e.g. from a debug menu or a launch argument) without a rebuild, and they all
/// default to a SAFE value — OFF — so behaviour is unchanged unless explicitly
/// opted in.
///
/// Each case's `rawValue` is the `UserDefaults` key, namespaced under
/// `featureFlag.` to avoid collisions with other stored values.
enum FeatureFlag: String, CaseIterable {

    /// Debug-only tracer: when ON, the Rust core logs every App Store Connect HTTP
    /// call it makes as a runnable cURL command (with pretty-printed JSON
    /// request/response) straight to the Xcode console. Intended purely for
    /// diagnosing the Rust-core ASC integration during development; it has no
    /// behavioural effect on the app and zero overhead when OFF. Toggle at launch
    /// via the launch argument `-featureFlag.useRustCoreDebugLogging YES`.
    ///
    /// Remote: resolved from Firebase Remote Config parameter
    /// `rust_core_debug_logging_enabled` (see `remoteConfigKey`), read at each
    /// Rust core connection, so a published change applies to the next
    /// connection. Debug-only by construction: the trace prints requests and
    /// responses whole and unredacted (tokens included), so its single gate,
    /// `RustCoreDebugLogger.make(featureFlags:)`, returns `nil` in any
    /// non-Debug build whatever this flag says. In Release the stored value,
    /// the launch argument and the remote key have no effect. The DEBUG
    /// payload dump of `AccountCrypto.decrypt` follows the same value and is
    /// `#if DEBUG` too. A stored value (the launch argument) wins over the
    /// remote one.
    /// Default: OFF.
    case useRustCoreDebugLogging = "featureFlag.useRustCoreDebugLogging"

    /// Gates every Google Play release write entry point (plan R6): the release
    /// detail's bottom bar and editable metadata, the swipe actions on release
    /// rows, the staged rollout sheet, the review checklist and the New Release
    /// / Promote sheet ("+" on the app detail and on a track). Read-only release
    /// status and detail are not gated. A wrong tap changes production for real
    /// users, so writes stay OFF until validated against a real account.
    /// Remote: resolved from Firebase Remote Config parameter
    /// `google_play_release_writes_enabled` (see `remoteConfigKey`), read each
    /// time a release screen resolves its write access, so screens built
    /// after a change use the new value. A stored value (e.g. the launch
    /// argument) wins over it, and the remote value wins over the fake data
    /// mode's session default (Firebase is not configured in that mode, so in
    /// practice the session default applies there).
    /// Default: OFF; ON while the DEBUG fake data mode runs (in memory only,
    /// see `FeatureFlags.sessionDefaults`). Toggle at launch with
    /// `-featureFlag.googlePlayReleaseWrites YES`.
    case googlePlayReleaseWrites = "featureFlag.googlePlayReleaseWrites"

    /// Gates adding NEW Google Play accounts (App Review guideline 2.3.10):
    /// the Google Play option of the provider pickers and of the wizard's Type
    /// step, the "Add" of the Google Play sidebar / Settings › Accounts
    /// section, importing a new Google Play account from a file and the fake
    /// data mode's Google Play account.
    /// Accounts already stored are never gated: they keep appearing in every
    /// account list, Home, the sidebar, the Home and WidgetKit widgets, All
    /// Reviews, Spotlight, deep links, background sync, the Authenticator and
    /// reconnect. A surface dedicated to Google Play (sidebar section,
    /// "Google Play" reviews filter, widget gallery) shows while the flag is
    /// ON or a Google Play account is stored, so with the flag OFF and no
    /// Google Play account there is no Google Play anywhere. The single policy
    /// is `FeatureFlags.canAddAccounts(of:)` / `showsProvider(_:accounts:)`.
    ///
    /// Remote: resolved from Firebase Remote Config parameter
    /// `google_play_accounts_enabled` (see `remoteConfigKey`), live — a
    /// change published in Firebase applies to the running app (provider
    /// pickers, sidebar and Settings sections, the widget mirror) without a
    /// relaunch (`FeatureFlagsStore`). A stored value (e.g. the launch
    /// argument `-featureFlag.googlePlayAccounts YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case googlePlayAccounts = "featureFlag.googlePlayAccounts"

    /// Gates "Sign in with Google" in Add Account for Google Play and Firebase
    /// (plan `google-sign-in.md` G9): the primary sign-in button and the
    /// picker of the Play apps / Firebase projects found. When OFF, Add
    /// Account shows only the service-account JSON form, as before. Google
    /// Play additionally needs `googlePlaySignIn` (single policy:
    /// `FeatureFlags.isGoogleSignInOffered(for:isConfigured:)`). Accounts
    /// already added with Google keep working whatever the flag says.
    /// Remote: a kill switch, resolved from Firebase Remote Config parameter
    /// `google_sign_in_enabled` (see `remoteConfigKey`), live — `false` hides
    /// Google sign-in for Google Play and Firebase in the running app (an Add
    /// Account screen already open updates its methods in place). A stored
    /// value (the launch argument) wins over it. Without Firebase the
    /// compiled-in default applies.
    /// Default: ON in every build (Debug and Release) now that Google has
    /// verified the app's OAuth brand.
    /// Toggle at launch with `-featureFlag.googleSignIn YES` / `NO`.
    case googleSignIn = "featureFlag.googleSignIn"

    /// Gates "Sign in with Google" for Google Play only, on top of
    /// `googleSignIn`: Google Play offers it only while BOTH flags are ON (and
    /// the build has an OAuth client ID); Firebase follows `googleSignIn`
    /// alone. When OFF, adding a Google Play account offers only the service
    /// account JSON key — no Method step, straight to the key form. The single
    /// policy is `FeatureFlags.isGoogleSignInOffered(for:isConfigured:)`.
    ///
    /// Not gated: Google Play accounts already added with Google
    /// (`authMethod == .googleSignIn`) stay listed, keep authenticating, and
    /// their "Sign In Again" reconnect still works — repairing an existing
    /// account is not a new connection (same precedent as `googleSignIn` and
    /// `appleIdSignIn`). The reconnect wizard never offers Google sign-in to
    /// an account that was not already a Google sign-in account.
    ///
    /// Remote: a kill switch, resolved from Firebase Remote Config parameter
    /// `google_play_sign_in_enabled` (see `remoteConfigKey`), live — a
    /// published change applies to the running app; an Add Account screen
    /// already open updates its methods in place. `false` hides Google
    /// sign-in for Google Play (Debug and Release), leaving only the service
    /// account key. A stored value (e.g. the launch argument
    /// `-featureFlag.googlePlaySignIn YES` / `NO`) wins over it. Without
    /// Firebase (no `GoogleService-Info.plist`, unit-test host, fake data
    /// mode) the compiled-in default applies.
    /// Default: ON in every build (Debug and Release).
    case googlePlaySignIn = "featureFlag.googlePlaySignIn"

    /// Gates asking Google for the two SENSITIVE OAuth scopes
    /// (`GoogleSensitiveScopeFeature`): `cloud-platform` (Remote Config) and
    /// `analytics.readonly` (Analytics), requested incrementally for accounts
    /// added with "Sign in with Google". While OFF, the app never asks Google
    /// for them, so Google's OAuth verification only covers the brand and the
    /// non-sensitive sign-in set: the Remote Config and Analytics screens of a
    /// Google sign-in account explain that they need a service account key
    /// instead of offering "Grant Access", and no sign-in, "Sign In Again" or
    /// incremental request includes them. A login that already granted a
    /// scope keeps using it; service-account accounts are never affected.
    /// The single policy is `GoogleSensitiveScopePolicy`.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `google_sensitive_scopes_enabled` (see `remoteConfigKey`), live, so it
    /// can be turned on once Google has verified the sensitive scopes. A
    /// stored value (e.g. the launch argument
    /// `-featureFlag.googleSensitiveScopes YES` / `NO`) wins over it.
    /// Default: ON in Debug builds, OFF in Release.
    case googleSensitiveScopes = "featureFlag.googleSensitiveScopes"

    /// Gates "Sign in with Apple ID" in Add Account for App Store Connect
    /// (plan `apple-id-sign-in.md` D6): the option next to the API key form
    /// and its three screens (Apple ID and password, two-factor code, team
    /// picker). When OFF, Add Account shows only the API key form, as before.
    /// Accounts already added with an Apple ID keep working whatever the flag
    /// says.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `apple_id_sign_in_enabled` (see `remoteConfigKey`), live — a published
    /// change applies to the running app; an Add Account screen already open
    /// updates its methods in place. In Release the option
    /// stays hidden until Remote Config sends `true`; `false` hides it again
    /// (Debug included). A stored value (e.g. the launch argument
    /// `-featureFlag.appleIdSignIn YES` / `NO`) wins over it. Without Firebase
    /// (no `GoogleService-Info.plist`, unit-test host, fake data mode) the
    /// compiled-in default applies.
    /// Default: ON in Debug builds, OFF in Release.
    case appleIdSignIn = "featureFlag.appleIdSignIn"

    /// Gates the account connection guide and everything around it: the
    /// paged "How It Works" guide shown before the first account connection
    /// (and reopened from Add Account), the method chooser of Add Account
    /// (the available ways to connect as equal cards, instead of the
    /// alternative sitting at the bottom of the form), the "How It Works"
    /// entry of Add Account, and the trust panel and "How Your Password Is
    /// Used" sheet of the App Store Connect email and password screen. When
    /// OFF, every Add Account entry point behaves exactly as before the flag.
    ///
    /// A kill switch, not a reveal: the feature ships visible (App Review sees
    /// it), and Firebase Remote Config `account_connection_guide_enabled =
    /// false` turns it off in the running app (live, `FeatureFlagsStore`).
    /// Never ship it OFF to reveal it
    /// remotely: that is the hidden-feature pattern of guideline 2.3.1.
    /// Default: ON in every build. Toggle at launch with
    /// `-featureFlag.accountConnectionGuide YES` / `NO`.
    case accountConnectionGuide = "featureFlag.accountConnectionGuide"

    /// Gates the on-device network audit (Settings › Privacy › Audit): the
    /// Settings row and the whole module, and the capture itself
    /// (`NetworkAuditBootstrap.install`, read once at launch: the URLProtocol
    /// recorder on `URLSession.shared` and on every session built from the
    /// default / ephemeral configurations, Firebase SDKs included) and the
    /// Rust core's audit hook (`NetworkAuditCoreSink`, passed as `auditSink:`
    /// to every core `connect…` and Apple ID sign-in). When OFF, nothing is
    /// installed, every core call gets `auditSink: nil` and nothing is
    /// recorded; an existing log stays on disk untouched (and is purged by
    /// retention once the flag is ON again). Ships in 2.5.0, so it defaults ON
    /// in every build (Debug and Release). Whatever the flag says, nothing is
    /// recorded in a unit-test host or in the DEBUG fake data mode (guards of
    /// `NetworkAuditBootstrap.install`).
    ///
    /// Remote: a kill switch, resolved from Firebase Remote Config parameter
    /// `network_audit_enabled` (see `remoteConfigKey`). Limitation: the
    /// URLSession capture is installed once in `StackConnectApp.init`, BEFORE
    /// Firebase and Remote Config, so the remote value never decides whether
    /// it is installed (only a stored value / launch argument or the
    /// compiled-in default does). The remote value still drives every later
    /// read: the Settings row, the connection guide's audit footnote, the deep
    /// link and the core audit sink (`false` stops core calls from being
    /// recorded; `true` cannot start a capture that was not installed).
    /// A stored value (the launch argument) wins over it.
    /// Default: ON in every build. Toggle at launch with
    /// `-featureFlag.networkAudit YES` / `NO`.
    case networkAudit = "featureFlag.networkAudit"

    /// Gates the unified account categories (plan
    /// `unified-account-categories.md`): Stores (App Store Connect, Google
    /// Play) and Growth (Firebase) screens built on the normalized category
    /// models (`NormalizedStore`, `ServiceRegistry`). Not wired to any UI yet:
    /// the foundation ships with no behaviour change.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `account_categories_enabled` (see `remoteConfigKey`), live: screens
    /// built after a change use the new value. A stored value (e.g. the launch argument
    /// `-featureFlag.accountCategories YES`) wins over it.
    /// Default: OFF in every build.
    case accountCategories = "featureFlag.accountCategories"

    /// Gates the code Feed (plan `code-repositories-and-feed.md`): Activity
    /// and the inbox (GitHub Notifications, GitLab To-Do, Azure DevOps
    /// Pending) and its entry, the bell of the account repository list
    /// (`CodeActivityFeedReading`, `CodeInboxReading`). Read it through
    /// `FeatureFlags.allowsCodeFeed`. When OFF, there is no Feed anywhere.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `code_feed_enabled` (see `remoteConfigKey`), live. A stored value
    /// (e.g. the launch argument `-featureFlag.codeFeed YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case codeFeed = "featureFlag.codeFeed"

    /// Gates the support sheets (plan `support-sheets.md`): two-step sheets
    /// asking to support the project (open source, GitHub star, App Store
    /// rating, Push plans, tip jar), at most one per launch with a growing
    /// backoff (`SupportSheetScheduler`, `SupportSheetLaunchNotice`). While
    /// ON, the automatic App Store review request on launches 3, 6, 9… is no
    /// longer made (the `appStoreRating` sheet owns the review,
    /// `PostSyncPrompts`) and the Home "support the project" card stays hidden
    /// (`TipJarPromptService`). OFF: everything as before.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `support_sheets_enabled` (see `remoteConfigKey`), read at each post-sync
    /// decision. A stored value (e.g. the launch argument
    /// `-featureFlag.supportSheets YES`) wins over it.
    /// Default: OFF in every build.
    case supportSheets = "featureFlag.supportSheets"

    /// Gates the full backup (plan `full-backup.md`): one encrypted
    /// `.scbackup` file with the accounts (credentials included), projects,
    /// Home layout and settings, exported on one iPhone and imported on
    /// another. Gates the Settings › Backup section (Export and Import), the
    /// onboarding's "restore from a backup" button and the `.scbackup` open
    /// handler (see `docs/FEATURE_FLAGS.md` for every read).
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `full_backup_enabled` (see `remoteConfigKey`), live. A stored value
    /// (e.g. the launch argument `-featureFlag.fullBackup YES`) wins over it.
    /// Default: OFF in every build.
    case fullBackup = "featureFlag.fullBackup"

    /// The compiled-in default used when no value is stored in `UserDefaults`.
    /// New flags ship OFF by default — the safe, fully-reversible value —
    /// except kill switches (`accountConnectionGuide`, `googlePlaySignIn`),
    /// which ship ON so the feature App Review sees is the one users get, and
    /// shipped features (`networkAudit`, `googleSignIn`), ON in every build.
    var defaultValue: Bool {
        switch self {
        case .useRustCoreDebugLogging, .googlePlayReleaseWrites, .googlePlayAccounts, .accountCategories, .codeFeed,
             .supportSheets, .fullBackup:
            return false
        case .googleSensitiveScopes, .appleIdSignIn:
            #if DEBUG
            return true
            #else
            return false
            #endif
        case .accountConnectionGuide, .networkAudit, .googleSignIn, .googlePlaySignIn:
            return true
        }
    }

    /// The Firebase Remote Config parameter (Bool) that drives this flag.
    /// Project rule: every flag has one, and the parameter is created in
    /// Firebase in the same task as the flag. Optional only so a future flag
    /// that truly cannot be driven remotely can opt out (explain why).
    var remoteConfigKey: String? {
        switch self {
        case .googlePlayAccounts:
            return "google_play_accounts_enabled"
        case .accountConnectionGuide:
            return "account_connection_guide_enabled"
        case .appleIdSignIn:
            return "apple_id_sign_in_enabled"
        case .googlePlaySignIn:
            return "google_play_sign_in_enabled"
        case .googleSensitiveScopes:
            return "google_sensitive_scopes_enabled"
        case .accountCategories:
            return "account_categories_enabled"
        case .codeFeed:
            return "code_feed_enabled"
        case .supportSheets:
            return "support_sheets_enabled"
        case .fullBackup:
            return "full_backup_enabled"
        case .useRustCoreDebugLogging:
            return "rust_core_debug_logging_enabled"
        case .googlePlayReleaseWrites:
            return "google_play_release_writes_enabled"
        case .googleSignIn:
            return "google_sign_in_enabled"
        case .networkAudit:
            return "network_audit_enabled"
        }
    }
}

#if DEBUG
/// DEBUG-only hook on every flag read (`FeatureFlags.readAuditor`): shows the
/// resolved value in a debug inspector and may replace it with an override
/// set there (`StackAuditFeatureFlagAuditor`).
protocol FeatureFlagReadAuditing: Sendable {
    func audit(_ flag: FeatureFlag, resolved: Bool) -> Bool
}
#endif

/// Remote values of the flags that have a `remoteConfigKey`. Returns `nil`
/// when the parameter is absent from the activated config (or the remote
/// source is unavailable), so the flag falls back to its default. Kept free of
/// Firebase types so `FeatureFlags` stays testable.
protocol RemoteFeatureValueProviding: Sendable {
    func boolValue(forKey key: String) -> Bool?
}

/// Resolves feature-flag values. Inject a custom `UserDefaults` in tests to
/// exercise both flag states without touching the shared store.
///
/// `@unchecked Sendable`: the only stored property is a `UserDefaults`, which is
/// documented as thread-safe, so this struct is safe to share across actors.
struct FeatureFlags: @unchecked Sendable {

    private let defaults: UserDefaults
    private let remoteValue: @Sendable (String) -> Bool?

    static let shared = FeatureFlags()

    /// The remote values currently activated (`RemoteFeatureFlagsBootstrap`
    /// through `FeatureFlagsStore`), or `nil` when Firebase isn't configured
    /// (no `GoogleService-Info.plist`, unit-test host, fake data mode). Set at
    /// startup, before any screen, then replaced whenever Remote Config
    /// activates new values (launch fetch, real-time update, return to the
    /// foreground). Every `isEnabled` read sees the latest value; screens
    /// that must redraw observe `FeatureFlagsStore` (or its `changes`).
    /// Lock-protected: flags are read from any thread.
    static var remoteValues: (any RemoteFeatureValueProviding)? {
        get { remoteValuesBox.value }
        set { remoteValuesBox.value = newValue }
    }

    private static let remoteValuesBox = RemoteValuesBox()

    /// Defaults for this launch only, applied between a stored value and the
    /// compiled-in default. Never persisted, so nothing leaks into a later
    /// launch. Set once at startup, before any screen exists — the DEBUG fake
    /// data mode turns `googlePlayReleaseWrites` ON this way
    /// (`FakeDataBootstrap.sessionDefaults(for:)`).
    nonisolated(unsafe) static var sessionDefaults: [FeatureFlag: Bool] = [:]

    #if DEBUG
    /// Sees every read and may override it (DEBUG only; set once at launch by
    /// `StackAuditBootstrap`, `nil` in unit-test hosts and fake data mode).
    nonisolated(unsafe) static var readAuditor: (any FeatureFlagReadAuditing)?
    #endif

    /// - Parameter remoteValues: the remote source to use. When omitted, the
    ///   current app-wide values (`FeatureFlags.remoteValues`) are read at
    ///   each `isEnabled` call, so a live update is seen right away.
    init(defaults: UserDefaults = .standard, remoteValues: (any RemoteFeatureValueProviding)? = nil) {
        self.defaults = defaults
        if let remoteValues {
            self.remoteValue = { remoteValues.boolValue(forKey: $0) }
        } else {
            self.remoteValue = { FeatureFlags.remoteValues?.boolValue(forKey: $0) }
        }
    }

    /// Returns the current value of `flag`. Precedence: a value stored in
    /// `UserDefaults` (a launch argument such as `-featureFlag.X YES` lands
    /// here too) > the remote value currently activated (flags with a
    /// `remoteConfigKey`) > the session default > the compiled-in default.
    func isEnabled(_ flag: FeatureFlag) -> Bool {
        let resolved = resolvedValue(of: flag)
        #if DEBUG
        if let auditor = Self.readAuditor {
            return auditor.audit(flag, resolved: resolved)
        }
        #endif
        return resolved
    }

    private func resolvedValue(of flag: FeatureFlag) -> Bool {
        if defaults.object(forKey: flag.rawValue) != nil {
            return defaults.bool(forKey: flag.rawValue)
        }
        if let key = flag.remoteConfigKey, let remote = remoteValue(key) {
            return remote
        }
        return Self.sessionDefaults[flag] ?? flag.defaultValue
    }

    /// Overrides `flag` at runtime (e.g. from a debug menu). Persists to the
    /// backing `UserDefaults`.
    func setEnabled(_ enabled: Bool, for flag: FeatureFlag) {
        defaults.set(enabled, forKey: flag.rawValue)
    }
}

/// Thread-safe holder of `FeatureFlags.remoteValues`: written on the main
/// actor by `FeatureFlagsStore`, read from any thread by `isEnabled`.
private final class RemoteValuesBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: (any RemoteFeatureValueProviding)?

    var value: (any RemoteFeatureValueProviding)? {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}
