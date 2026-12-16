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
    /// Default: OFF.
    case useRustCoreDebugLogging = "featureFlag.useRustCoreDebugLogging"

    /// Gates every Google Play release write entry point (plan R6): the release
    /// detail's bottom bar and editable metadata, the swipe actions on release
    /// rows, the staged rollout sheet, the review checklist and the New Release
    /// / Promote sheet ("+" on the app detail and on a track). Read-only release
    /// status and detail are not gated. A wrong tap changes production for real
    /// users, so writes stay OFF until validated against a real account.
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
    /// Default: ON in Debug builds, OFF in Release until the sign-in is
    /// verified on device. Toggle at launch with
    /// `-featureFlag.googleSignIn YES` / `NO`.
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
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `google_play_sign_in_enabled` (see `remoteConfigKey`), live — a
    /// published change applies to the running app; an Add Account screen
    /// already open updates its methods in place. In Release Google
    /// Play offers only the service account key until Remote Config sends
    /// `true`; `false` hides Google sign-in for Google Play again (Debug
    /// included). A stored value (e.g. the launch argument
    /// `-featureFlag.googlePlaySignIn YES` / `NO`) wins over it. Without
    /// Firebase (no `GoogleService-Info.plist`, unit-test host, fake data
    /// mode) the compiled-in default applies.
    /// Default: ON in Debug builds, OFF in Release.
    case googlePlaySignIn = "featureFlag.googlePlaySignIn"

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
    /// in every build (Debug and Release). Still local only (no Remote Config):
    /// the launch argument `-featureFlag.networkAudit NO` turns it off. Whatever
    /// the flag says, nothing is recorded in a unit-test host or in the DEBUG
    /// fake data mode (guards of `NetworkAuditBootstrap.install`).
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

    /// Gates Projects: user-made groups of items from any account (App
    /// Store Connect apps, Google Play apps, Firebase projects, code host
    /// repositories), each project showing its items grouped by store like
    /// the accounts list (`StackProject`, `StackProjectStore`). Read by the
    /// Home's Projects card (under the Accounts card), the split view
    /// sidebar's Projects item and the fake data mode's demo project. Stored
    /// projects stay on the device while the flag is OFF (only the entry
    /// points hide); an account deletion still removes its items from them.
    /// The previous Projects feature and its stored data were removed
    /// (`LegacyProjectsCleanup`).
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `projects_enabled` (see `remoteConfigKey`), live — the Home card and
    /// the sidebar item appear or disappear in the running app (a split
    /// view on the Projects item falls back to the Dashboard). A stored
    /// value (e.g. the launch argument `-featureFlag.projects YES`) wins
    /// over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case projects = "featureFlag.projects"

    /// Gates Today (plan `today.md`): the first tab of the compact tab bar
    /// is titled "Today" (`sun.max`) and its root is the Today feed — what is
    /// live, what needs attention, the numbers and the new reviews across
    /// every connected account, built from stored data only — instead of the
    /// Apps Home. The Apps Home stays, unchanged, as "All apps and accounts",
    /// pushed from Today. On iPad the split view's Dashboard shows Today.
    /// When OFF, the tab is "Apps" (`apps.iphone`) and everything is exactly
    /// as before; the read state (`today.readState`) stays in storage.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `today_enabled` (see `remoteConfigKey`), live — the first tab (and the
    /// split view's Dashboard) switches between Today and Apps in the running
    /// app. A stored value (e.g.
    /// the launch argument `-featureFlag.today YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case today = "featureFlag.today"

    /// Gates code navigation (plan `code-navigation.md`): a code host
    /// repository's screen becomes the repository home (branch picker,
    /// latest run, recent commits) and gains Branches, Commits, Commit
    /// detail, Diff and Runs, read through `CodeHostBrowsing`. When OFF, the
    /// repository detail is exactly as before.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `code_browsing_enabled` (see `remoteConfigKey`), live: an open
    /// repository screen switches between home and detail.
    /// A stored value (e.g. the launch argument `-featureFlag.codeBrowsing
    /// YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case codeBrowsing = "featureFlag.codeBrowsing"

    /// Gates the CI write actions (plan `code-navigation.md`, phase 5):
    /// restart failed jobs, restart all, cancel and run a workflow /
    /// pipeline (`CodeHostCIWriting`), on the code navigation screens and on
    /// the run detail (`PipelineRunDetail`). Only effective with
    /// `codeBrowsing` ON as well — read it through
    /// `FeatureFlags.allowsCodeHostCIWrites`, never on its own. When OFF,
    /// every code host screen is read only.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `code_host_ci_writes_enabled` (see `remoteConfigKey`), live: open
    /// screens show or hide the CI actions. A stored value (e.g. the launch argument
    /// `-featureFlag.codeHostCIWrites YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case codeHostCIWrites = "featureFlag.codeHostCIWrites"

    /// Gates repository discovery (plan `code-repositories-and-feed.md`):
    /// the Watching / Starred scopes and the global search of the account
    /// repository list, and Star / Watch / Fork on the repository home
    /// (`CodeRepositoryStarring`, `CodeRepositoryWatching`,
    /// `CodeRepositorySearching`). Only effective with `codeBrowsing` ON as
    /// well: read it through `FeatureFlags.allowsCodeDiscovery`, never on its
    /// own. When OFF, the repository list and home are exactly as before.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `code_discovery_enabled` (see `remoteConfigKey`), live. A stored value
    /// (e.g. the launch argument `-featureFlag.codeDiscovery YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case codeDiscovery = "featureFlag.codeDiscovery"

    /// Gates issues / work items (plan `code-repositories-and-feed.md`): the
    /// Issues (Azure DevOps: Work items) list, detail and new issue reached
    /// from the repository home (`CodeIssueReading`, `CodeIssueWriting`).
    /// Only effective with `codeBrowsing` ON as well: read it through
    /// `FeatureFlags.allowsCodeIssues`, never on its own. When OFF, there is
    /// no Issues entry anywhere.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `code_issues_enabled` (see `remoteConfigKey`), live. A stored value
    /// (e.g. the launch argument `-featureFlag.codeIssues YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case codeIssues = "featureFlag.codeIssues"

    /// Gates the code Feed (plan `code-repositories-and-feed.md`): Activity
    /// and the inbox (GitHub Notifications, GitLab To-Do, Azure DevOps
    /// Pending) and its entry, the bell of the account repository list
    /// (`CodeActivityFeedReading`, `CodeInboxReading`). Only effective with
    /// `codeBrowsing` ON as well: read it through
    /// `FeatureFlags.allowsCodeFeed`, never on its own. When OFF, there is no
    /// Feed anywhere.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `code_feed_enabled` (see `remoteConfigKey`), live. A stored value
    /// (e.g. the launch argument `-featureFlag.codeFeed YES`) wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case codeFeed = "featureFlag.codeFeed"

    /// Gates the CI/CD run Live Activity (lock screen and Dynamic Island)
    /// over push: Settings › Push › GitHub (`GitHubPushSettingsView`, per-repository
    /// toggles that create the webhooks, `CIPushSubscriptionService`) and the
    /// push token forwarding (`LiveActivityTokenObserver`). The activities
    /// are started (push-to-start), updated and ended only by the
    /// StackConnect relay; the app never starts or updates one. When turned
    /// OFF, every CI Live Activity ends at once (`.immediate`), the token
    /// forwarding stops and Settings › Push is hidden (the webhooks stay).
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `ci_live_activity_enabled` (see `remoteConfigKey`), live. A stored
    /// value (e.g. the launch argument `-featureFlag.ciLiveActivity YES`)
    /// wins over it.
    /// Default: OFF, including in the DEBUG fake data mode.
    case ciLiveActivity = "featureFlag.ciLiveActivity"

    /// Gates the StackConnect Push pages of the first-launch onboarding
    /// (`Modules/PushOnboarding`): after Projects and before the app lock,
    /// three pages that explain push (a lock-screen example picked by the
    /// onboarding profile, the alerts, privacy), the subscription paywall
    /// (or "Already subscribed"), the notification permission, "Choose what
    /// sends alerts" and the setup of the chosen webhooks. Shown only on
    /// iOS 17.2 or later and once at least one account is connected. When
    /// OFF the onboarding goes from Projects straight to the app lock, as
    /// before. The push services it turns on follow `ciLiveActivity`.
    ///
    /// Remote: a reveal, resolved from Firebase Remote Config parameter
    /// `push_onboarding_enabled` (see `remoteConfigKey`), live. A stored
    /// value (e.g. the launch argument `-featureFlag.pushOnboarding YES`)
    /// wins over it. The parameter must be OFF before a release while
    /// billing (plan `push-subscription.md` U6) is stubbed.
    /// Default: OFF in every build, including the DEBUG fake data mode.
    case pushOnboarding = "featureFlag.pushOnboarding"

    /// The compiled-in default used when no value is stored in `UserDefaults`.
    /// New flags ship OFF by default — the safe, fully-reversible value —
    /// except kill switches (`accountConnectionGuide`), which ship ON so the
    /// feature App Review sees is the one users get, and shipped local
    /// features (`networkAudit`), ON in every build.
    var defaultValue: Bool {
        switch self {
        case .useRustCoreDebugLogging, .googlePlayReleaseWrites, .googlePlayAccounts, .accountCategories, .projects,
             .today, .codeBrowsing, .codeHostCIWrites, .codeDiscovery, .codeIssues, .codeFeed, .ciLiveActivity, .pushOnboarding:
            return false
        case .googleSignIn, .googlePlaySignIn, .appleIdSignIn:
            #if DEBUG
            return true
            #else
            return false
            #endif
        case .accountConnectionGuide, .networkAudit:
            return true
        }
    }

    /// The Firebase Remote Config parameter (Bool) that drives this flag, or
    /// `nil` for a local-only flag.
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
        case .accountCategories:
            return "account_categories_enabled"
        case .projects:
            return "projects_enabled"
        case .today:
            return "today_enabled"
        case .codeBrowsing:
            return "code_browsing_enabled"
        case .codeHostCIWrites:
            return "code_host_ci_writes_enabled"
        case .codeDiscovery:
            return "code_discovery_enabled"
        case .codeIssues:
            return "code_issues_enabled"
        case .codeFeed:
            return "code_feed_enabled"
        case .ciLiveActivity:
            return "ci_live_activity_enabled"
        case .pushOnboarding:
            return "push_onboarding_enabled"
        case .useRustCoreDebugLogging, .googlePlayReleaseWrites, .googleSignIn, .networkAudit:
            return nil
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
