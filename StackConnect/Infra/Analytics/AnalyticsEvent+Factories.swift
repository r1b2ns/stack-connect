import Foundation
import StackProtocols

/// Event and parameter names used across the app. Centralised so providers,
/// tests and dashboards agree on one spelling.
enum AnalyticsEventName {
    static let screenView = "screen_view"
    static let buttonTap = "button_tap"
    static let action = "action"
    static let analyticsDisabled = "analytics_disabled"
    static let analyticsEnabled = "analytics_enabled"
    /// An error became visible (full screen or inline). A distinct concept
    /// from `action`: it reports what the user *saw*, whatever caused it.
    static let errorShown = "error_shown"
    /// The app was opened (or brought to a screen) from outside: a
    /// notification, a widget or a `stackconnect://` URL.
    static let appOpenedFrom = "app_opened_from"
}

enum AnalyticsParameterKey {
    static let screenName = "screen_name"
    static let buttonName = "button_name"
    static let actionName = "action_name"
    static let result = "result"

    // Optional, PII-free extra parameters shared by `action` events.
    static let count = "count"
    static let failedCount = "failed_count"
    static let enabled = "enabled"
    static let kind = "kind"
    /// "Ask an Admin": which code host permission is asked for
    /// (`CodeHostPermissionKind` raw value). Never the message.
    static let permission = "permission"
    /// The segment picked on a screen with tabs (the pull request detail's
    /// `overview` / `conversation`).
    static let tab = "tab"
    /// Pull request reviews: a changed file was marked viewed (`true`) or
    /// not (`false`).
    static let viewed = "viewed"
    /// Pull request reviews: the review's verdict (`comment`, `approve`,
    /// `request_changes`).
    static let verdict = "verdict"
    /// Pull request reviews: the merge method (`merge`, `squash`, `rebase`,
    /// `rebase_merge`, `fast_forward`).
    static let method = "method"
    /// Pull request merges: the merge bypassed the branch rules / policies
    /// (`true`) or not (`false`).
    static let bypass = "bypass"
    /// Repository Settings: which setting changed (a fixed name, never a
    /// value).
    static let setting = "setting"
    /// A fork of the default branch only (fork sheet).
    static let defaultBranchOnly = "default_branch_only"
    /// Why an issue was closed (`completed`, `not_planned`).
    static let closeReason = "close_reason"
    static let hasExpiration = "has_expiration"
    static let scoped = "scoped"
    /// Settings › Push: which runs of a repository start a Live Activity
    /// (`CIPushScope` raw value: `mine` / `all`).
    static let scope = "scope"
    static let hasAccountHolder = "has_account_holder"
    /// A star rating (1–5) used as a filter — never review content.
    static let rating = "rating"
    /// Number of Remote Config conditions in a published template.
    static let conditionCount = "condition_count"
    /// A tip's App Store product ID (a fixed catalog value, never user data).
    static let productId = "product_id"
    /// Why a failure happened, as an `AnalyticsErrorCategory` raw value — the
    /// only error information ever sent (never the error's text).
    static let errorCategory = "error_category"
    /// How an error was shown: `AnalyticsErrorPresentation` raw value.
    static let presentation = "presentation"
    /// What started a sync: `SyncTrigger` raw value. Also on `purchase_tip`
    /// `success`: `background` when the tip completed outside the purchase
    /// flow (Ask to Buy approval, interrupted purchase finished later).
    static let trigger = "trigger"
    /// How long work took, bucketed: `AnalyticsDurationBucket` raw value.
    static let durationBucket = "duration_bucket"
    /// Account deletion: how many webhooks stayed on a provider.
    static let warningCount = "warning_count"
    /// A Google Play track, by kind only: `AnalyticsTrackKind` raw value
    /// (custom track names are user-chosen, so never sent).
    static let track = "track"
    /// Whether a Google Play write was sent for review right away.
    static let sendForReview = "send_for_review"
    /// Where an app open came from: `DeepLinkSource` raw value. Also where a
    /// split view navigation / menu command came from:
    /// `AnalyticsNavigationOrigin` raw value (`navigate`, `find`, `refresh`).
    static let source = "source"
    /// The deep-link route kind opened: `AnalyticsDeepLinkDestination` raw
    /// value. Also the split view sidebar item kind opened by `navigate`:
    /// `AnalyticsSidebarDestination` raw value.
    static let destination = "destination"
    /// Number of results of a search, bucketed: `AnalyticsCountBucket` raw value.
    static let resultCountBucket = "result_count_bucket"
    /// How a new account authenticates: `AccountAuthMethod.analyticsValue`.
    /// Sent by `create_account` for Google sign-in (`google_sign_in`, with
    /// `count` accounts added); absent for the key-file path.
    static let authMethod = "auth_method"
    /// How many requested Google scopes the user left unticked on the consent
    /// page (never which ones by name beyond this count).
    static let missingScopeCount = "missing_scope_count"
    /// Which field of the App Store Connect API key form a local format check
    /// rejected, next to `error_category=validation` on `create_account`:
    /// `AnalyticsErrorField` raw value. Never the value typed.
    static let errorField = "error_field"
    /// The kind of App Store Connect API key chosen on the account wizard's
    /// Method step (Team / Individual API Key), on `create_account` from the
    /// key-file form and on `account_wizard_finished`: `AnalyticsKeyType` raw
    /// value (`team`, `individual`). Never the key or its IDs.
    static let keyType = "key_type"
    /// The HTTP status a failed onboarding call got (`create_account`,
    /// `google_sign_in`, `apple_id_sign_in`, `account_wizard_finished`), as an
    /// int. See `AnalyticsFailure`.
    static let httpStatus = "http_status"
    /// The server's machine error code of that failure, only when it passes
    /// `AnalyticsServerError.safeCode` (letters, digits, `_`, `.`, `-`, at
    /// most 60): `NOT_AUTHORIZED`, `PERMISSION_DENIED`, `invalid_grant`… Never
    /// the server's detail or description text.
    static let errorCode = "error_code"
    /// For `error_category` `unknown` / `network` only: the Swift error's type
    /// and case or code (`AnalyticsErrorType.describe`), e.g. `URLError.-1009`.
    /// Never its message.
    static let errorType = "error_type"
    /// `account_wizard_finished`: the furthest wizard step reached, as its
    /// `AnalyticsScreen` raw value (`account_wizard_type` …
    /// `account_wizard_done`).
    static let lastStep = "last_step"
    /// `account_wizard_finished`: how many create / sign-in / import attempts
    /// the wizard session made (successful or not), as an int. On the
    /// account wizard's Cancel `button_tap`: the same count bucketed
    /// (`AnalyticsSmallCountBucket`: `"0"`, `"1"`, `"2"`, `"3+"`).
    static let attempts = "attempts"
    /// The account wizard's Cancel `button_tap`: whether anything was
    /// entered before leaving (`"true"` / `"false"`) — a credential or key
    /// field, a `.p8` / `.scexport` file, a Google sign-in. Never what.
    static let hasInput = "has_input"
    /// How an automatic Apple ID sign-in ended:
    /// `AppleSessionAutoReauthOutcome` raw value.
    static let outcome = "outcome"
    /// `export_backup`: whether the file is protected with a password
    /// (`yes` / `no`).
    static let password = "password"
    /// `export_backup`: the backup section keys exported, comma separated
    /// (`BackupSection` raw values, display order). Never their content.
    static let sections = "sections"
    /// `export_backup`: how many accounts went in, bucketed
    /// (`AnalyticsCountBucket` raw value).
    static let accountsBucket = "accounts_bucket"
    /// `import_backup_result`: how many items were imported, bucketed
    /// (`AnalyticsCountBucket` raw value).
    static let importedBucket = "imported_bucket"
    /// `import_backup_result`: how many items failed, bucketed.
    static let failedBucket = "failed_bucket"
    /// `import_backup_result`: the conflict choice used for the accounts
    /// already on the device (`replace`, `keep_both`, `skip`, `mixed`,
    /// `none`). `backup_conflict_choice`: the choice tapped.
    static let conflictChoice = "conflict_choice"
    /// The Today section of a card (`TodaySection.analyticsValue`); the
    /// onboarding Link Items section of a toggled row (suggested / manual / provider).
    static let section = "section"
    /// `now_widget_see_all`: the widget's item count, bucketed
    /// (`NowWidgetTotalBucket` raw value).
    static let total = "total"
    /// Now: the widget an event happened in (`NowWidgetKind.analyticsValue`).
    static let widget = "widget"
    /// `now_widget_tap`: what was tapped (`NowWidgetElement` raw value).
    static let element = "element"
    /// `now_edit_mode_exited`: the widgets added, removed and moved while
    /// Now's edit mode was on.
    static let changes = "changes"
    /// `now_widget_moved`: the widget's position before and after the move
    /// (from 0).
    static let fromIndex = "from_index"
    static let toIndex = "to_index"
    /// The account type behind a Today card (`ProviderType` raw value). On
    /// the account wizard's events (`create_account`, `google_sign_in`,
    /// `apple_id_sign_in`, `account_wizard_finished`, its `screen_view`s):
    /// the onboarding's catalog name (`ProviderType.onboardingAnalyticsValue`:
    /// app_store_connect, google_play, …), next to `kind` kept as it was.
    static let provider = "provider"
    /// A delivery's state (`DeliveryState.analyticsValue`).
    static let state = "state"

    // First-launch onboarding (`Modules/Onboarding`): catalog values only.
    /// The welcome page shown or left (1–3).
    static let page = "page"
    /// An account category (`AccountCategory` raw value: code / stores / growth).
    static let category = "category"
    /// A connect loop shown again after the account wizard closed.
    static let returning = "returning"
    /// An onboarding project item was checked (`true`) or unchecked.
    static let selected = "selected"
    /// The item belongs to the product suggestion the project started from.
    static let suggested = "suggested"
    /// The project creation step a Continue left (`name`, `items`); the
    /// support sheet's step (1 or 2, an int).
    static let step = "step"
    /// The project started from a product suggestion.
    static let fromSuggestion = "from_suggestion"
    /// How many items of that suggestion the project kept.
    static let suggestedKept = "suggested_kept"
    /// The project was saved with a description (never its text).
    static let hasDescription = "has_description"
    /// The project's name was changed on the onboarding Review step.
    static let nameEditedInReview = "name_edited_in_review"
    /// How many store sections (App Store Connect, Google Play, Firebase, Code) the project's items span.
    static let sectionCount = "section_count"
    /// The onboarding profile (`OnboardingProfile` raw value, or `none`).
    static let profile = "profile"
    /// Projects created during the onboarding.
    static let projectCount = "project_count"
    /// `onboarding_completed`: the app lock is on when the onboarding ends.
    static let appLock = "app_lock"
    /// `onboarding_home_preset`: the profile's widgets replaced the Home
    /// (`false`: the Home already had a layout or accounts, kept as it was).
    static let applied = "applied"
    /// `onboarding_completed`: how the push pages ended (subscribed /
    /// declined / skipped).
    static let push = "push"
    /// The push paywall offers the free trial.
    static let trial = "trial"
    /// The push paywall found a subscription already active.
    static let subscribed = "subscribed"
    /// My runs / All runs of the push setup (`mine` / `all`).
    static let mode = "mode"

    // Onboarding step timing and abandon (`onboarding_started`,
    // `onboarding_step_exit`, `onboarding_backgrounded`, `onboarding_resumed`,
    // `onboarding_abandoned`): catalog values, ints and buckets only.
    /// `onboarding_started`: how the onboarding was reached
    /// (`OnboardingEntry` raw value: first_launch / reset / resumed).
    static let entry = "entry"
    /// `onboarding_started`: the push pages may show (iOS 17.2+).
    static let offersPush = "offers_push"
    /// `onboarding_started`: the app lock step is offered.
    static let offersAppLock = "offers_app_lock"
    /// `onboarding_started`: how many connect loops are offered.
    static let connectSteps = "connect_steps"
    /// `onboarding_step_exit`: the visit order of the left step in this
    /// onboarding (1 = the first step shown; every entry counts, going back
    /// included).
    static let stepIndex = "step_index"
    /// `onboarding_step_exit`: how the step was left (`AnalyticsStepExit`
    /// raw value).
    static let exit = "exit"
    /// Seconds spent on a step, capped at `AnalyticsStepTiming.maxSeconds`.
    static let stepDurationSeconds = "step_duration_s"
    /// Seconds since the onboarding started, capped at
    /// `AnalyticsStepTiming.maxSeconds`.
    static let totalDurationSeconds = "total_duration_s"
    /// `onboarding_backgrounded`: the account wizard opened from the
    /// onboarding was on screen.
    static let inWizard = "in_wizard"
    /// `onboarding_resumed`: how long the app was away
    /// (`AnalyticsAwayBucket` raw value).
    static let awayBucket = "away_bucket"
    /// `onboarding_abandoned`: time on the last step, bucketed
    /// (`AnalyticsDurationBucket` raw value).
    static let lastStepDurationBucket = "last_step_duration_bucket"
    /// `onboarding_abandoned`: time in the onboarding, bucketed
    /// (`AnalyticsDurationBucket` raw value).
    static let totalDurationBucket = "total_duration_bucket"
    /// `onboarding_abandoned`: the app was in the background when it was
    /// last seen (`false`: probably killed or crashed in the foreground).
    static let wasBackgrounded = "was_backgrounded"
    /// `onboarding_abandoned`: time from the last moment seen to this
    /// launch (`AnalyticsAwayBucket` raw value).
    static let sinceBucket = "since_bucket"
    /// `error_shown` of the push paywall and the onboarding's app lock: which
    /// message showed (`PushPaywallMessageReason` raw value, or `cancelled` /
    /// `failed` for the app lock). Never the message.
    static let reason = "reason"
    /// The connect loop's `screen_view`: the providers offered, as their
    /// comma-separated catalog names (`ProviderType.onboardingAnalyticsValue`).
    static let providers = "providers"
    /// The connect loop's `screen_view`: accounts of that loop's category
    /// already stored.
    static let accountCount = "account_count"

    // Support sheets (`Modules/SupportSheet`): counters and flags only.
    /// The support sheet's step 1 `screen_view`: how many times this kind
    /// was presented, this time included.
    static let timesShown = "times_shown"
    /// The support sheet's step 1 `screen_view`: how many support sheets
    /// were presented, this one included (drives the backoff).
    static let shownCount = "shown_count"
    /// The support sheet's step 1 `screen_view`: the app launch number.
    static let launchCount = "launch_count"
    /// Every support sheet event of a DEBUG forced presentation
    /// (`-SupportSheetForce`): `true`. Absent otherwise.
    static let forced = "forced"

    /// Shape of an account export (never its content): whether it expires and
    /// whether it is restricted to a subset of apps.
    static func exportParameters(expirationDate: Date?, appsBundles: [String]?) -> [String: AnalyticsValue] {
        [
            hasExpiration: .bool(expirationDate != nil),
            scoped: .bool(!(appsBundles ?? []).isEmpty)
        ]
    }

    // Standard parameters attached by `AnalyticsService` to every event.
    static let appVersion = "app_version"
    static let buildNumber = "build_number"
    static let platform = "platform"
    static let osVersion = "os_version"
}

/// Typed factories so call sites never build raw event strings.
extension AnalyticsEvent {

    /// A screen became visible.
    static func screenView(_ screen: AnalyticsScreen) -> AnalyticsEvent {
        AnalyticsEvent(
            name: AnalyticsEventName.screenView,
            parameters: [AnalyticsParameterKey.screenName: .string(screen.rawValue)]
        )
    }

    /// A screen became visible, with typed, PII-free extra `parameters`
    /// (the onboarding's page, category, …) — `screen_name` always wins.
    static func screenView(_ screen: AnalyticsScreen, parameters: [String: AnalyticsValue]) -> AnalyticsEvent {
        AnalyticsEvent(
            name: AnalyticsEventName.screenView,
            parameters: parameters.merging([AnalyticsParameterKey.screenName: .string(screen.rawValue)]) { _, reserved in reserved }
        )
    }

    /// The user tapped `button` on `screen`.
    static func buttonTap(_ button: AnalyticsButton, on screen: AnalyticsScreen) -> AnalyticsEvent {
        buttonTap(button, on: screen, parameters: [:])
    }

    /// The user tapped `button` on `screen`, with typed, PII-free extra
    /// `parameters` (flags, buckets) — `button_name` / `screen_name` always win.
    static func buttonTap(
        _ button: AnalyticsButton,
        on screen: AnalyticsScreen,
        parameters: [String: AnalyticsValue]
    ) -> AnalyticsEvent {
        let reserved: [String: AnalyticsValue] = [
            AnalyticsParameterKey.buttonName: .string(button.rawValue),
            AnalyticsParameterKey.screenName: .string(screen.rawValue)
        ]
        return AnalyticsEvent(
            name: AnalyticsEventName.buttonTap,
            parameters: parameters.merging(reserved) { _, reserved in reserved }
        )
    }

    /// Meaningful work happened on `screen`, optionally with its outcome.
    /// `parameters` must only carry typed, PII-free values (counts, flags,
    /// enum raw values) — the reserved keys above always win.
    ///
    /// `screen` is `nil` only for work no screen owns (a background sync, the
    /// launch notification prompt, the app-wide offline banner): the event is
    /// then sent without `screen_name`.
    static func action(
        _ action: AnalyticsAction,
        on screen: AnalyticsScreen?,
        result: AnalyticsResult? = nil,
        parameters: [String: AnalyticsValue] = [:]
    ) -> AnalyticsEvent {
        var merged = parameters
        merged[AnalyticsParameterKey.actionName] = .string(action.rawValue)
        merged[AnalyticsParameterKey.screenName] = nil
        if let screen {
            merged[AnalyticsParameterKey.screenName] = .string(screen.rawValue)
        }
        if let result {
            merged[AnalyticsParameterKey.result] = .string(result.rawValue)
        }
        return AnalyticsEvent(name: AnalyticsEventName.action, parameters: merged)
    }

    /// An error became visible on `screen` (`nil` when no tracked screen is
    /// above it). Only the category is sent, never the message. `parameters`
    /// adds typed, PII-free details (the push paywall's `reason`); the keys
    /// set here always win.
    static func errorShown(
        on screen: AnalyticsScreen?,
        presentation: AnalyticsErrorPresentation,
        category: AnalyticsErrorCategory?,
        parameters extra: [String: AnalyticsValue] = [:]
    ) -> AnalyticsEvent {
        var parameters: [String: AnalyticsValue] = extra
        parameters[AnalyticsParameterKey.screenName] = nil
        parameters[AnalyticsParameterKey.errorCategory] = nil
        parameters[AnalyticsParameterKey.presentation] = .string(presentation.rawValue)
        if let screen {
            parameters[AnalyticsParameterKey.screenName] = .string(screen.rawValue)
        }
        if let category {
            parameters[AnalyticsParameterKey.errorCategory] = .string(category.rawValue)
        }
        return AnalyticsEvent(name: AnalyticsEventName.errorShown, parameters: parameters)
    }

    /// The app opened `destination` from `source`. Never the URL or its ids.
    static func appOpened(from source: DeepLinkSource, destination: AnalyticsDeepLinkDestination) -> AnalyticsEvent {
        AnalyticsEvent(
            name: AnalyticsEventName.appOpenedFrom,
            parameters: [
                AnalyticsParameterKey.source: .string(source.rawValue),
                AnalyticsParameterKey.destination: .string(destination.rawValue)
            ]
        )
    }

    /// A split view sidebar destination opened from `origin` (no screen: the
    /// split view root is not one). Only the item kind, never an account.
    static func navigate(to item: RootSidebarItem, from origin: AnalyticsNavigationOrigin) -> AnalyticsEvent {
        navigate(to: AnalyticsSidebarDestination(item), from: origin)
    }

    /// A root destination opened from `origin`: a split view sidebar item, or
    /// a compact tab (`RootTab.analyticsDestination`). No screen.
    static func navigate(to destination: AnalyticsSidebarDestination, from origin: AnalyticsNavigationOrigin) -> AnalyticsEvent {
        .action(
            .navigate,
            on: nil,
            parameters: [
                AnalyticsParameterKey.destination: .string(destination.rawValue),
                AnalyticsParameterKey.source: .string(origin.rawValue)
            ]
        )
    }

    /// A support sheet was presented (its step 1 is on screen), once per
    /// presentation: `kind`, `step` 1 and the presentation's counters
    /// (`times_shown`, `shown_count`, `launch_count`; `forced` in DEBUG
    /// forced runs).
    static func supportSheetShown(kind: SupportSheetKind, context: SupportSheetPresentationContext) -> AnalyticsEvent {
        var parameters = supportSheetParameters(kind: kind, step: 1)
        parameters[AnalyticsParameterKey.timesShown] = .int(context.kindShownCount)
        parameters[AnalyticsParameterKey.shownCount] = .int(context.shownCount)
        parameters[AnalyticsParameterKey.launchCount] = .int(context.launchCount)
        return screenView(.supportSheet, parameters: parameters)
    }

    /// A support sheet step was reached for the first time in a
    /// presentation (step 2; step 1 is `supportSheetShown`): `kind`
    /// (`SupportSheetKind` raw value) and `step`. Going back to a step seen
    /// already sends nothing.
    static func supportSheetStep(kind: SupportSheetKind, step: Int) -> AnalyticsEvent {
        screenView(.supportSheet, parameters: supportSheetParameters(kind: kind, step: step))
    }

    /// How step 2's primary ended, once per presentation: `outcome`
    /// (`SupportSheetRouteResult` raw value).
    static func supportSheetOutcome(kind: SupportSheetKind, outcome: SupportSheetRouteResult) -> AnalyticsEvent {
        .action(.supportSheetOutcome, on: .supportSheet, parameters: [
            AnalyticsParameterKey.kind: .string(kind.rawValue),
            AnalyticsParameterKey.outcome: .string(outcome.rawValue)
        ])
    }

    /// A support sheet of `kind` was left unanswered by the previous run
    /// (the app was killed, or crashed, with it up): sent at the next launch,
    /// without a screen.
    static func supportSheetAbandoned(kind: SupportSheetKind) -> AnalyticsEvent {
        .action(.supportSheetAbandoned, on: nil, parameters: [
            AnalyticsParameterKey.kind: .string(kind.rawValue)
        ])
    }

    /// A support sheet button (`continue`, `not_now`,
    /// `support_sheet_primary`) on `step` of `kind`.
    static func supportSheetTap(_ button: AnalyticsButton, kind: SupportSheetKind, step: Int) -> AnalyticsEvent {
        buttonTap(button, on: .supportSheet, parameters: supportSheetParameters(kind: kind, step: step))
    }

    private static func supportSheetParameters(kind: SupportSheetKind, step: Int) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(kind.rawValue),
            AnalyticsParameterKey.step: .int(step)
        ]
    }

    /// An account expiry sheet step reached for the first time in a
    /// presentation (step 1 when it shows, step 2 after Continue): `kind`
    /// (`AccountExpiryKind` raw value) and `step`. Nothing about the account.
    static func accountExpirySheetStep(kind: AccountExpiryKind, step: Int) -> AnalyticsEvent {
        screenView(.accountExpirySheet, parameters: accountExpiryParameters(kind: kind, step: step))
    }

    /// An account expiry sheet button (`continue`, `reimport`, `not_now`) on
    /// `step` of `kind`.
    static func accountExpirySheetTap(_ button: AnalyticsButton, kind: AccountExpiryKind, step: Int) -> AnalyticsEvent {
        buttonTap(button, on: .accountExpirySheet, parameters: accountExpiryParameters(kind: kind, step: step))
    }

    /// How the account expiry sheet ended, once per presentation.
    static func accountExpirySheetOutcome(kind: AccountExpiryKind, outcome: AccountExpirySheetOutcome) -> AnalyticsEvent {
        .action(.accountExpiryOutcome, on: .accountExpirySheet, parameters: [
            AnalyticsParameterKey.kind: .string(kind.rawValue),
            AnalyticsParameterKey.outcome: .string(outcome.rawValue)
        ])
    }

    private static func accountExpiryParameters(kind: AccountExpiryKind, step: Int) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(kind.rawValue),
            AnalyticsParameterKey.step: .int(step)
        ]
    }

    /// The opt-out "last event", sent right before sending stops.
    static let analyticsDisabled = AnalyticsEvent(name: AnalyticsEventName.analyticsDisabled)

    /// Sent right after the user turns analytics back on.
    static let analyticsEnabled = AnalyticsEvent(name: AnalyticsEventName.analyticsEnabled)
}

extension AnalyticsParameterKey {
    /// `delete_account`'s parameters: the provider, how many webhooks
    /// stayed on it and how long the deletion took (bucketed).
    static func accountDeletionParameters(kind: ProviderType, report: AccountDeletionReport) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(kind.rawValue),
            AnalyticsParameterKey.warningCount: .int(report.warningCount),
            AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket(seconds: report.duration).rawValue)
        ]
    }
}
