#if DEBUG
import Foundation

/// Launch switches of the DEBUG-only fake data (demo accounts) mode.
///
/// - `-StackFakeData YES` (launch argument, read like the `UserDefaults`
///   argument domain) or `STACK_FAKE_DATA=1` (environment) runs the app entirely
///   on invented data: no network, no Keychain, no App Group store.
/// - `-StackFakeDataReset YES` or `STACK_FAKE_DATA_RESET=1` wipes the fake store
///   and seeds it again. It only has an effect together with the mode itself.
/// - `-StackFakeDataWidgets YES` or `STACK_FAKE_DATA_WIDGETS=1` also writes the
///   WidgetKit snapshot and the widget icons into the App Group, so the
///   home-screen widgets show the fake data (App Store screenshots). Without it
///   they stay on the real data. Only with the mode itself.
/// - `-StackFakePlayDeveloperId <value>` stores `<value>` verbatim as the fake
///   Google Play account's developer ID at launch (bypassing the input
///   normalizer), e.g. `abc` to see the Users tab's "invalid developer ID"
///   error and its report. Only with the mode itself.
/// - `-StackFakeDataEmpty YES` starts from an empty fake store (no account
///   at all, wiped at every launch): the Home's "Connect Your Accounts"
///   state, used by the UI tests. Only with the mode itself.
/// - `-StackFakePlayQuota YES` makes every fake Play release-summary request
///   fail with the core's quota error (Http 429), to see the app list's quota
///   cooldown and its footer. Only with the mode itself.
/// - `-StackFakeAppleIdSession YES` seeds the personal App Store Connect
///   account ("Jordan Avery (Personal)") as added with email and password
///   (an Apple ID session) instead of an API key, to see what such accounts
///   can't use (`AccountFeature`, e.g. App Detail's disabled Analytics).
///   Only with the mode itself.
/// - `-StackFakeCodeHosts <hosts>` seeds a Northwind account only for the
///   listed code hosts (comma-separated `CodeHostKind` raw values, e.g.
///   `gitlab` or `github,gitlab`; `none` for no code host account). Without
///   it every code host (GitHub, GitLab, Azure DevOps) gets one. Used by the
///   UI tests that need a single host. Only with the mode itself.
/// - `-StackFakeAccountDeletionHold <seconds>` keeps the account deletion
///   screen on its running state at least that long (default 1 second), so
///   the UI tests can inspect it. Only with the mode itself.
/// - `-StackFakeExtraAccounts <n>` seeds `n` more accounts on top of the
///   default set, spread across every provider type (App Store Connect,
///   Firebase, Google Play when seeded, and the seeded code hosts), with
///   distinct names and placeholder credentials, e.g. `12` to see a crowded
///   account list or Delete All Accounts' running screen overflow. Invalid
///   or negative values are ignored (none). Only with the mode itself.
/// - `-StackFakeAscWebhookRemoved YES` drops one enabled app's webhook from
///   the in-memory App Store Connect at launch (as if deleted there), so
///   Settings › Push › App Store Connect shows its "Deleted in App Store
///   Connect" row with "Recreate". With no app on yet, Northwind's Ledger
///   Pocket is listed as on with a missing webhook. Only with the mode
///   itself.
///
/// - `-StackFakeLiveActivities YES` starts the two demo Live Activities
///   locally (a GitHub CI run and an App Review), so the widget extension
///   draws them on the Lock Screen (App Store screenshots). See
///   `FakeLiveActivityStarter`. Only with the mode itself.
///
/// The scheme "StackConnect Fake Data" (project.yml) pre-fills both arguments so
/// they can be toggled in Xcode's scheme editor. See `docs/FAKE_DATA.md`.
struct FakeDataMode: Equatable, Sendable {

    static let argumentKey = "StackFakeData"
    static let resetArgumentKey = "StackFakeDataReset"
    static let environmentKey = "STACK_FAKE_DATA"
    static let resetEnvironmentKey = "STACK_FAKE_DATA_RESET"
    static let widgetsArgumentKey = "StackFakeDataWidgets"
    static let widgetsEnvironmentKey = "STACK_FAKE_DATA_WIDGETS"
    static let playDeveloperIdArgumentKey = "StackFakePlayDeveloperId"
    static let playQuotaArgumentKey = "StackFakePlayQuota"
    static let emptyArgumentKey = "StackFakeDataEmpty"
    static let appleIdSessionArgumentKey = "StackFakeAppleIdSession"
    static let codeHostsArgumentKey = "StackFakeCodeHosts"
    static let accountDeletionHoldArgumentKey = "StackFakeAccountDeletionHold"
    static let extraAccountsArgumentKey = "StackFakeExtraAccounts"
    static let ascWebhookRemovedArgumentKey = "StackFakeAscWebhookRemoved"
    static let firebaseAnalyticsDeniedArgumentKey = "StackFakeFirebaseAnalyticsDenied"
    static let projectIconsArgumentKey = "StackFakeProjectIcons"
    static let liveActivitiesArgumentKey = "StackFakeLiveActivities"

    /// Run on fake data.
    let isEnabled: Bool

    /// Wipe the fake store and seed it again (only meaningful when enabled).
    let shouldReset: Bool

    /// Feed the home-screen widgets (App Group) with the fake data (only
    /// meaningful when enabled).
    let feedsHomeScreenWidgets: Bool

    /// Developer ID forced on the fake Play account, verbatim (only meaningful
    /// when enabled).
    let playDeveloperId: String?

    /// Fake Play release-summary requests answer with a quota error (only
    /// meaningful when enabled).
    let simulatesPlayQuota: Bool

    /// No account is seeded and the store is wiped at every launch (only
    /// meaningful when enabled).
    let startsEmpty: Bool

    /// The personal App Store Connect account is an Apple ID session account
    /// (only meaningful when enabled).
    let seedsAppleIdSession: Bool

    /// The code hosts that get a Northwind account (only meaningful when
    /// enabled). Every host unless `-StackFakeCodeHosts` narrows it.
    let codeHosts: Set<CodeHostKind>

    /// How long the account deletion screen stays on its running state at
    /// least, in seconds (only meaningful when enabled). `nil`: the default.
    let accountDeletionHold: TimeInterval?

    /// How many accounts are seeded on top of the default set (only
    /// meaningful when enabled). `0` unless `-StackFakeExtraAccounts`.
    let extraAccounts: Int

    /// One enabled App Store Connect app's webhook is missing at launch
    /// (only meaningful when enabled).
    let removesAscWebhook: Bool

    /// Firebase's Analytics link (`analyticsDetails`) answers 403
    /// `PERMISSION_DENIED` (only meaningful when enabled).
    let deniesFirebaseAnalytics: Bool

    /// A second demo project ("Ledger", symbol icon) next to Trailhead (app
    /// icon).
    let seedsProjectIcons: Bool

    /// The demo Live Activities are started at launch (only meaningful when
    /// enabled).
    let startsLiveActivities: Bool

    /// The switches this process was launched with.
    static let current = FakeDataMode(
        arguments: ProcessInfo.processInfo.arguments,
        environment: ProcessInfo.processInfo.environment
    )

    init(
        isEnabled: Bool,
        shouldReset: Bool,
        feedsHomeScreenWidgets: Bool = false,
        playDeveloperId: String? = nil,
        simulatesPlayQuota: Bool = false,
        startsEmpty: Bool = false,
        seedsAppleIdSession: Bool = false,
        codeHosts: Set<CodeHostKind> = Set(CodeHostKind.allCases),
        accountDeletionHold: TimeInterval? = nil,
        extraAccounts: Int = 0,
        removesAscWebhook: Bool = false,
        deniesFirebaseAnalytics: Bool = false,
        seedsProjectIcons: Bool = false,
        startsLiveActivities: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.shouldReset = isEnabled && shouldReset
        self.feedsHomeScreenWidgets = isEnabled && feedsHomeScreenWidgets
        self.playDeveloperId = isEnabled ? playDeveloperId : nil
        self.simulatesPlayQuota = isEnabled && simulatesPlayQuota
        self.startsEmpty = isEnabled && startsEmpty
        self.seedsAppleIdSession = isEnabled && seedsAppleIdSession
        self.codeHosts = isEnabled ? codeHosts : []
        self.accountDeletionHold = isEnabled ? accountDeletionHold : nil
        self.extraAccounts = isEnabled ? max(extraAccounts, 0) : 0
        self.removesAscWebhook = isEnabled && removesAscWebhook
        self.deniesFirebaseAnalytics = isEnabled && deniesFirebaseAnalytics
        self.seedsProjectIcons = isEnabled && seedsProjectIcons
        self.startsLiveActivities = isEnabled && startsLiveActivities
    }

    /// Parses the launch arguments (`-Key value`, the `UserDefaults` argument
    /// domain syntax) and the environment. The argument wins over the environment
    /// when both are present.
    init(arguments: [String], environment: [String: String]) {
        let enabled = Self.flag(Self.argumentKey, in: arguments)
            ?? Self.truthy(environment[Self.environmentKey])
            ?? false
        let reset = Self.flag(Self.resetArgumentKey, in: arguments)
            ?? Self.truthy(environment[Self.resetEnvironmentKey])
            ?? false
        let widgets = Self.flag(Self.widgetsArgumentKey, in: arguments)
            ?? Self.truthy(environment[Self.widgetsEnvironmentKey])
            ?? false
        self.init(
            isEnabled: enabled,
            shouldReset: reset,
            feedsHomeScreenWidgets: widgets,
            playDeveloperId: Self.value(Self.playDeveloperIdArgumentKey, in: arguments),
            simulatesPlayQuota: Self.flag(Self.playQuotaArgumentKey, in: arguments) ?? false,
            startsEmpty: Self.flag(Self.emptyArgumentKey, in: arguments) ?? false,
            seedsAppleIdSession: Self.flag(Self.appleIdSessionArgumentKey, in: arguments) ?? false,
            codeHosts: Self.codeHosts(Self.value(Self.codeHostsArgumentKey, in: arguments)),
            accountDeletionHold: Self.value(Self.accountDeletionHoldArgumentKey, in: arguments)
                .flatMap(TimeInterval.init)
                .flatMap { $0 >= 0 ? $0 : nil },
            extraAccounts: Self.value(Self.extraAccountsArgumentKey, in: arguments)
                .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                .flatMap { $0 >= 0 ? $0 : nil } ?? 0,
            removesAscWebhook: Self.flag(Self.ascWebhookRemovedArgumentKey, in: arguments) ?? false,
            deniesFirebaseAnalytics: Self.flag(Self.firebaseAnalyticsDeniedArgumentKey, in: arguments) ?? false,
            seedsProjectIcons: Self.flag(Self.projectIconsArgumentKey, in: arguments) ?? false,
            startsLiveActivities: Self.flag(Self.liveActivitiesArgumentKey, in: arguments) ?? false
        )
    }

    // MARK: - Parsing

    /// Value of `-key value` in `arguments`, or `nil` when the key is absent or
    /// has no value. The last occurrence wins, like the argument domain.
    private static func flag(_ key: String, in arguments: [String]) -> Bool? {
        var result: Bool?
        for (index, argument) in arguments.enumerated() where argument == "-\(key)" {
            let valueIndex = arguments.index(after: index)
            guard valueIndex < arguments.endIndex else { continue }
            result = truthy(arguments[valueIndex])
        }
        return result
    }

    /// Raw value of `-key value` in `arguments` (last occurrence wins).
    private static func value(_ key: String, in arguments: [String]) -> String? {
        var result: String?
        for (index, argument) in arguments.enumerated() where argument == "-\(key)" {
            let valueIndex = arguments.index(after: index)
            guard valueIndex < arguments.endIndex else { continue }
            result = arguments[valueIndex]
        }
        return result
    }

    /// The hosts listed in `-StackFakeCodeHosts` (`none` → no host, unknown
    /// names ignored), or every host when the argument is absent.
    private static func codeHosts(_ raw: String?) -> Set<CodeHostKind> {
        guard let raw else { return Set(CodeHostKind.allCases) }
        let names = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return Set(names.compactMap(CodeHostKind.init(rawValue:)))
    }

    /// `YES` / `true` / `1` → true, `NO` / `false` / `0` → false (case-insensitive),
    /// anything else (or `nil`) → `nil`.
    private static func truthy(_ raw: String?) -> Bool? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        switch raw {
        case "yes", "true", "1": return true
        case "no", "false", "0": return false
        default: return nil
        }
    }
}
#endif
