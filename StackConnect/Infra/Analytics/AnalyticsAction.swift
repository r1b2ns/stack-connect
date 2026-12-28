import Foundation

/// Outcome events for meaningful (usually async) work, sent as `action_name`
/// with `action` events alongside an optional `AnalyticsResult`. Generic names
/// (`refresh`, …) are reused across screens; `screen_name` disambiguates.
enum AnalyticsAction: String, CaseIterable, Sendable {

    // MARK: Generic
    case refresh = "refresh"
    /// A screen's first (automatic) load, as opposed to `refresh` (pull to
    /// refresh, Retry). Sent with its outcome and `error_category`.
    case load = "load"
    /// A search session on a `.searchable` list: once per session, with
    /// `result_count_bucket` only — never the query (`View.trackSearch`).
    case search = "search"

    // MARK: Sync & connectivity
    /// One `SyncService` run (not a coalesced call), with `trigger`,
    /// `duration_bucket`, `count` / `failed_count` (accounts) and
    /// `error_category` on failure. Sent without `screen_name` from the
    /// background refresh task.
    case sync = "sync"
    /// The global offline banner appeared (once per appearance, no screen).
    case offlineBannerShown = "offline_banner_shown"

    // MARK: Notifications & prompts
    /// The system notification permission prompt was answered: `success`
    /// (granted), `cancelled` (denied) or `failure`.
    case requestNotificationPermission = "request_notification_permission"
    /// The App Store review request was handed to StoreKit (which decides
    /// whether it is actually displayed).
    case reviewPromptRequested = "review_prompt_requested"
    /// The Home "support the project" card became visible.
    case tipCardShown = "tip_card_shown"

    // MARK: Home
    case shareAgreementsRequest = "share_agreements_request"
    case addWidget = "add_widget"
    case removeWidget = "remove_widget"
    case reorderWidgets = "reorder_widgets"

    // MARK: Today
    /// A Today card was opened, with `kind` (the card kind, a fixed value),
    /// `section` and `provider` (the account type). Never names or ids.
    case todayCardOpened = "today_card_opened"
    /// "See all · N" of a Now list widget, with `kind` (the widget kind) and
    /// `total` (`NowWidgetTotalBucket`: `1-4`, `5-20`, `21+`). Replaces
    /// `today_section_see_all`.
    case nowWidgetSeeAll = "now_widget_see_all"
    /// "All apps and accounts" at the top of Now (opens the Accounts list).
    /// No parameters.
    case nowAllAppsOpened = "now_all_apps_opened"
    /// A Live or Needs attention card was dismissed, with `widget`
    /// (`live`, `attention`), `kind` (the card kind, as `today_card_opened`),
    /// `provider` and `method` (`context_menu` on Now, `swipe` in a full
    /// list, `voiceover`); the
    /// screen (`today` or `now_widget_list`) is `screen_name`.
    case nowCardDismissed = "now_card_dismissed"
    /// A tap on a Now widget element, with `widget` (the widget kind),
    /// `element` (`NowWidgetElement`: `header`, `item`, `metric`, `review`,
    /// `see_all`) and `destination` (the route it opens, a fixed value:
    /// `TodayDestination.analyticsRoute`); the screen (`today` or
    /// `now_widget_list`) is `screen_name`.
    case nowWidgetTap = "now_widget_tap"
    /// Edit mode was entered, with `source` (`long_press`, `voiceover`,
    /// `gallery`).
    case nowEditModeEntered = "now_edit_mode_entered"
    /// OK left Now's edit mode, with `changes` (the widgets added, removed
    /// and moved while it was on).
    case nowEditModeExited = "now_edit_mode_exited"
    /// A widget left Now after the user confirmed, with `kind` (the widget
    /// kind) and `source` (`edit_mode`, `gallery`).
    case nowWidgetRemoved = "now_widget_removed"
    /// The removal of a widget was cancelled, with `kind` and `source`
    /// (`edit_mode`, `gallery`).
    case nowWidgetRemoveCancelled = "now_widget_remove_cancelled"
    /// A widget was dragged (or moved with VoiceOver) to another place on
    /// Now, with `kind`, `from_index` and `to_index` (positions in the
    /// layout, from 0).
    case nowWidgetMoved = "now_widget_moved"
    /// The Widgets gallery opened, with `source` (`toolbar`, `edit_mode`,
    /// `empty_state`).
    case nowWidgetsOpened = "now_widgets_opened"
    /// A widget was added to Now from the gallery, with `kind` and `source`
    /// (how the gallery was opened: `toolbar`, `edit_mode`, `empty_state`).
    case nowWidgetAdded = "now_widget_added"
    /// The delivery tracker was opened, with `kind` (the store of its builds,
    /// or of its apps before a build matched: `testflight`, `google_play`,
    /// `app_distribution`, or `mixed`) and `state` (`running`, `waiting`, `processing`, `ready`,
    /// `failed`).
    case deliveryOpened = "delivery_opened"

    // MARK: Split view (iPad / Mac)
    /// A split view sidebar destination was opened, with `destination`
    /// (`AnalyticsSidebarDestination`) and `source` (`AnalyticsNavigationOrigin`:
    /// sidebar click, menu / keyboard command, dashboard KPI tile or the
    /// compact tab bar). Sent without `screen_name`, and only when the
    /// selection actually changes.
    case navigate = "navigate"
    /// The Find menu command (⌘F) asked the screen on display to focus its
    /// search field, with `source`. Never the search text.
    case find = "find"

    // MARK: Settings
    case deleteAllAccounts = "delete_all_accounts"
    case togglePreReviewChecklist = "toggle_pre_review_checklist"
    /// Settings › Security › Require Face ID (the app lock), with `enabled`;
    /// `success`, or `cancelled` when the owner authentication was declined.
    case toggleAppLock = "toggle_app_lock"
    /// Settings › Security › Lock After, with `kind` (`AppLockInterval.analyticsValue`).
    case setAppLockInterval = "set_app_lock_interval"

    // MARK: Push
    /// Settings › Push: a repository turned on for live CI runs (its
    /// webhook created on the host and the relay), or its scope changed.
    /// `success`, or `failure` with
    /// `error_category`. Always with `kind` (the host) and `scope` (`mine` /
    /// `all`). Never a repository or login.
    case enableCIPush = "enable_ci_push"
    /// Settings › Push: a repository turned off (its webhook removed), same
    /// parameters.
    case disableCIPush = "disable_ci_push"
    /// Settings › Push › Notifications: a code host alert category turned
    /// on or off (`/v1/alert-prefs`), with `kind` (`PushAlertCategory` raw
    /// value) and `enabled`; `success`, or `failure` with `error_category`.
    case toggleAlertCategory = "toggle_alert_category"
    /// Settings › Push › App Store Connect: an app turned on (its webhook
    /// and relay hook created); `success`, or `failure` with
    /// `error_category`. Never an app id or name.
    case enableAppStorePush = "enable_asc_push"
    /// Settings › Push › App Store Connect: an app turned off, same
    /// parameters.
    case disableAppStorePush = "disable_asc_push"
    /// Settings › Push › App Store Connect: "Send test" (a webhook ping);
    /// `success`, or `failure` with `error_category`.
    case sendAppStorePushTest = "send_asc_push_test"
    /// Settings › Push › App Store Connect: "Recreate" on an app whose
    /// webhook was deleted in App Store Connect (a new webhook and relay
    /// hook); `success`, or `failure` with `error_category`. Never an app id
    /// or name.
    case recreateAppStorePush = "recreate_asc_push"
    /// Settings › Push › App Store Connect: an app's "Revenue alerts" turned
    /// on (a relay revenue hook set as its App Store Server Notifications
    /// URL); `success`, or `failure` with `error_category` (`duplicate`: the
    /// app already sends them to another URL, left as it is). Never an app
    /// id, name or URL.
    case enableRevenueAlerts = "enable_revenue_alerts"
    /// Settings › Push › App Store Connect: an app's "Revenue alerts" turned
    /// off, same parameters.
    case disableRevenueAlerts = "disable_revenue_alerts"
    /// The Approve / Reject action of a "Deploy waiting for approval" push,
    /// or the Approve / Reject button of the CI run Live Activity, with
    /// `verdict` (`approved` / `rejected`) and `source`
    /// (`AnalyticsDeploymentReviewSource`: `notification`,
    /// `live_activity`); `success`, or `failure`
    /// with `error_category` (`forbidden`: the user can't review it,
    /// `duplicate`: already reviewed, `network`, `server`,
    /// `invalid_credentials`: account or token gone, `validation`: a GitLab
    /// job waiting to be run, not approved). Never a repository, run or
    /// environment.
    case reviewDeployment = "review_deployment"

    // MARK: Tip jar
    /// Sent with the outcome and `product_id` only: never a price, receipt or
    /// transaction identifier. `source=support_sheet` when the tip jar was
    /// opened from the `tipJar` support sheet.
    case purchaseTip = "purchase_tip"

    // MARK: Support sheets
    /// How a support sheet's step 2 primary ended, with `kind` and `outcome`
    /// (`SupportSheetRouteResult`: `link_opened`, `review_requested`,
    /// `subscribed`, `declined`, `skipped`, `closed`, `tipped`, `no_tip`).
    case supportSheetOutcome = "support_sheet_outcome"
    /// A support sheet left unanswered (the app killed with it up), with
    /// `kind`, reported at the next launch without a screen.
    case supportSheetAbandoned = "support_sheet_abandoned"

    // MARK: Account expiry sheet
    /// How the account expiry sheet ended, once per presentation, with `kind`
    /// (`expired`, `expiringSoon`) and `outcome` (`reimport_opened`,
    /// `not_now`).
    case accountExpiryOutcome = "account_expiry_outcome"

    // MARK: Accounts
    case createAccount = "create_account"
    /// A code host token replaced in place (reconnect).
    case updateToken = "update_token"
    case saveAccount = "save_account"
    case deleteAccount = "delete_account"
    /// Projects: a project saved as new, saved after an
    /// edit, or deleted, with `result` and the item count bucket.
    case createProject = "create_project"
    case updateProject = "update_project"
    case deleteProject = "delete_project"
    /// The Project Icon sheet's OK: the icon picked for the editor's draft
    /// (`kind`: `initials`, `symbol`, `photo` or `app`; never a name or file).
    case setProjectIcon = "set_project_icon"
    case exportAccount = "export_account"
    /// A full backup file was created (`result`; `password` yes / no,
    /// `sections`, `accounts_bucket`, `error_category` on failure).
    /// `cancelled`: the user backed out of the missing credentials alert.
    case exportBackup = "export_backup"
    /// A backup file was opened (`result`; `source`: `settings`,
    /// `onboarding`, `open_file`; `password` yes / no; `error_category` on
    /// failure: `wrong_password`, `invalid_file`, `unsupported_version`,
    /// `unknown`). `cancelled`: the password screen was closed.
    case importBackup = "import_backup"
    /// A backup was restored: `imported_bucket`, `failed_bucket`,
    /// `conflict_choice`; `result=failure` with `error_category=storage`
    /// when nothing could be written.
    case importBackupResult = "import_backup_result"
    /// The backup import's file picker closed: `success` or `cancelled`
    /// (`failure` with `error_category=unknown` when the picker failed).
    case pickBackupFile = "pick_backup_file"
    case importAccount = "import_account"
    case reimportAccount = "reimport_account"
    /// The account wizard's import file picker closed: `success` (a
    /// `.scexport` file picked), `cancelled` (closed without a file) or
    /// `failure` with `error_category` (`invalid_file`: another kind of file,
    /// such as a `.p8` key; `unknown`: the picker failed). Never the file name.
    case pickImportFile = "pick_import_file"
    /// The Add Account wizard closed (Cancel, Done, or any other dismissal),
    /// once per wizard session: `success` (at least one account added or
    /// imported) or `cancelled` (closed without one). Sent without a screen
    /// (the wizard is gone), with `kind` and `auth_method` (`key_file`,
    /// `google_sign_in`, `apple_id_sign_in`, `import`) once chosen, `key_type`
    /// (`team`, `individual`) once an App Store Connect API key kind is chosen,
    /// `last_step` (furthest step reached), `attempts`, and for `cancelled`
    /// the `error_category` / `error_field` / `http_status` / `error_code` /
    /// `error_type` of the last failed attempt. Not sent when reconnecting an
    /// existing account.
    case accountWizardFinished = "account_wizard_finished"
    /// Cancel on the account wizard's App Store Connect API key Credentials
    /// step (flag `appleIdSignIn` ON) showed the rescue prompt offering
    /// email and password instead, once per wizard. Its answer is the
    /// `button_tap` `rescue_accepted` or `cancel` (Cancel Anyway), or the
    /// action `rescue_dismissed` when closed without either.
    case rescueShown = "rescue_shown"
    /// The account wizard's cancel rescue prompt (after `rescue_shown`) was
    /// closed without choosing "Use Email and Password" or "Cancel Anyway";
    /// the wizard stays open on the API key Credentials step. Sent once per
    /// prompt, on `account_wizard_credentials`.
    case rescueDismissed = "rescue_dismissed"
    /// "Sign in with Google" opened Google's page from Add Account, with `kind`
    /// (provider). The first step of the Google sign-in funnel.
    case googleSignInStarted = "google_sign_in_started"
    /// The Google sign-in finished: `success` (consent completed, with
    /// `missing_scope_count` for unticked checkboxes), `cancelled` (sheet
    /// closed) or `failure` with `error_category`. Sent with `kind`. The
    /// accounts then added are `create_account` with `auth_method`.
    /// Also sent by the Firebase screens' "Sign in again" (expired or revoked
    /// login), on that screen, after `google_sign_in_started`.
    case googleSignIn = "google_sign_in"
    /// "Grant access" on a Firebase screen of a Google sign-in account opened
    /// Google's page for one extra (sensitive) scope, with `kind`
    /// (`GoogleSensitiveScopeFeature.analyticsValue`: `remote_config`, `analytics`).
    case googleScopeGrantStarted = "google_scope_grant_started"
    /// The extra-scope request finished: `success` (granted), `cancelled`
    /// (sheet closed) or `failure` with `error_category` (`scope_denied` when
    /// the checkbox was left unticked). Sent with `kind`.
    case googleScopeGrant = "google_scope_grant"
    /// "Sign in with Apple ID" sent the Apple ID and password (Add Account, or
    /// a sign-in again after an expired session). The first step of the
    /// Apple ID funnel. Never carries the Apple ID, the password or the code.
    case appleIdSignInStarted = "apple_id_sign_in_started"
    /// A two-factor code was requested by text message ("Send SMS instead"):
    /// `success`, or `failure` with `error_category`.
    case appleIdCodeRequested = "apple_id_code_requested"
    /// The Apple ID sign-in finished: `success` (signed in, with `count` of
    /// teams), `cancelled` (closed before the end) or `failure` with
    /// `error_category` (`invalid_credentials` for a wrong password or code,
    /// `forbidden` when the Apple ID needs action at appleid.apple.com,
    /// `network`, `server`, `unknown`). The accounts then added are
    /// `create_account` with `auth_method=apple_id_sign_in`.
    case appleIdSignIn = "apple_id_sign_in"
    /// App Store Connect stopped accepting an Apple ID session: its accounts
    /// need a new sign-in. Sent once per expiry, screen-less.
    case appleSessionExpired = "apple_session_expired"
    /// An expired Apple ID session was signed in again on its own with the
    /// password saved on the device (once per expiry, foreground only),
    /// screen-less. `outcome`: `done` (`success`), `needs_code` (`pending`:
    /// Apple sent a code, the user finishes from the Home banner),
    /// `invalid_credentials` or `failed` (`failure`, with `error_category`).
    /// Never carries the Apple ID or the password.
    case appleSessionAutoReauth = "apple_session_auto_reauth"

    // MARK: Activation
    /// The install's "first value" moment: the first time an app list loaded
    /// with at least one app. Sent once per install (`FirstAppsLoadedTracker`)
    /// with `count` (apps in that list) and `kind` (provider).
    case firstAppsLoaded = "first_apps_loaded"

    // MARK: Apps
    case syncApps = "sync_apps"
    case toggleArchive = "toggle_archive"
    case toggleFavorite = "toggle_favorite"
    /// A repository added to a code host account's scope.
    case importRepository = "import_repository"
    /// A repository taken out of a code host account's scope.
    case stopImportingRepository = "stop_importing_repository"

    // MARK: App Information / Privacy / Accessibility
    case updateContentRights = "update_content_rights"
    case updatePrimaryLocale = "update_primary_locale"
    case updateCategory = "update_category"
    case updateAgeRating = "update_age_rating"
    case updateAppPrivacy = "update_app_privacy"
    case updateAccessibility = "update_accessibility"
    case publishAccessibility = "publish_accessibility"
    case createAccessibility = "create_accessibility"
    case deleteAccessibility = "delete_accessibility"
    case updateAppReviewInfo = "update_app_review_info"
    case createLocalization = "create_localization"
    case updateLocalization = "update_localization"
    case deleteLocalization = "delete_localization"

    // MARK: Screenshots
    case downloadScreenshots = "download_screenshots"
    case deleteScreenshots = "delete_screenshots"

    // MARK: Versions
    case createVersion = "create_version"
    case deleteVersion = "delete_version"
    case preSubmitValidation = "pre_submit_validation"
    case submitForReview = "submit_for_review"
    case cancelReview = "cancel_review"
    case releaseVersion = "release_version"
    case rejectVersion = "reject_version"
    case cancelSubmission = "cancel_submission"
    case completePhasedRelease = "complete_phased_release"
    case pausePhasedRelease = "pause_phased_release"
    case updatePhasedRelease = "update_phased_release"
    case updateReleaseType = "update_release_type"
    case updatePromotionalText = "update_promotional_text"
    case updateDescription = "update_description"
    case updateWhatsNew = "update_whats_new"
    case saveVersionMetadata = "save_version_metadata"
    case selectBuild = "select_build"

    // MARK: Submissions
    case submitSubmission = "submit_submission"
    case discardSubmission = "discard_submission"

    // MARK: TestFlight / Builds
    case createBetaGroup = "create_beta_group"
    case deleteBetaGroup = "delete_beta_group"
    case updateBetaGroup = "update_beta_group"
    case expireBuild = "expire_build"
    case addBuildToGroup = "add_build_to_group"
    case removeBuildFromGroup = "remove_build_from_group"
    case submitBuildForBetaReview = "submit_build_for_beta_review"
    case inviteTester = "invite_tester"
    case inviteTesters = "invite_testers"
    case importTesters = "import_testers"
    case removeTester = "remove_tester"
    case resendInvite = "resend_invite"
    case updateBetaAppReviewInfo = "update_beta_app_review_info"
    case deleteBetaFeedback = "delete_beta_feedback"
    case loadCrashLog = "load_crash_log"
    /// A crash feedback exported as a zip (`crashlog.crash` + `feedback.json`) and shared.
    case shareCrashFeedback = "share_crash_feedback"
    /// Every screenshot of a screenshot feedback exported as a zip (images + `feedback.json`) and shared.
    case shareFeedbackScreenshots = "share_feedback_screenshots"
    /// One screenshot of a screenshot feedback downloaded and shared as an image.
    case shareFeedbackScreenshot = "share_feedback_screenshot"

    // MARK: Subscription Offer Codes
    case createOfferCode = "create_offer_code"
    case deactivateOfferCode = "deactivate_offer_code"
    case createCustomOfferCode = "create_custom_offer_code"
    case deactivateCustomOfferCode = "deactivate_custom_offer_code"
    case createOfferCodeBatch = "create_offer_code_batch"
    case deactivateOfferCodeBatch = "deactivate_offer_code_batch"
    /// The codes of a one-time-use batch downloaded and shared as CSV.
    case shareOfferCodeBatch = "share_offer_code_batch"

    // MARK: Certificates / Identifiers / Profiles / Devices
    case importCsr = "import_csr"
    case createCertificate = "create_certificate"
    case downloadCertificate = "download_certificate"
    case revokeCertificate = "revoke_certificate"
    case createBundleId = "create_bundle_id"
    case renameBundleId = "rename_bundle_id"
    case deleteBundleId = "delete_bundle_id"
    case enableCapability = "enable_capability"
    case disableCapability = "disable_capability"
    case createProfile = "create_profile"
    case downloadProfile = "download_profile"
    case deleteProfile = "delete_profile"
    case registerDevice = "register_device"
    case renameDevice = "rename_device"
    case toggleDeviceStatus = "toggle_device_status"
    case loadDevicesFile = "load_devices_file"
    case importDevices = "import_devices"

    // MARK: Users
    case inviteUser = "invite_user"
    case deleteUser = "delete_user"
    case updateUserRole = "update_user_role"
    case updateUserAccess = "update_user_access"
    case updateVisibleApps = "update_visible_apps"
    case updateUserPermissions = "update_user_permissions"
    case updateAppAccess = "update_app_access"
    case removeAppAccess = "remove_app_access"
    case saveDeveloperId = "save_developer_id"

    // MARK: Analytics reports
    case toggleHidden = "toggle_hidden"
    case enableReports = "enable_reports"
    case reactivateReports = "reactivate_reports"
    case deleteFiles = "delete_files"
    case shareFiles = "share_files"

    // MARK: Ratings & Reviews / Reply templates
    case filterReviews = "filter_reviews"
    case replyToReview = "reply_to_review"
    case updateReviewReply = "update_review_reply"
    case deleteReviewResponse = "delete_review_response"
    case createReplyTemplate = "create_reply_template"
    case updateReplyTemplate = "update_reply_template"
    case deleteReplyTemplate = "delete_reply_template"

    // MARK: Firebase / Google Play
    case reorderServices = "reorder_services"
    case createFirebaseApp = "create_firebase_app"
    case deleteFirebaseApp = "delete_firebase_app"
    case updateNickname = "update_nickname"
    case publishRemoteConfig = "publish_remote_config"
    /// A condition built with the rule builder was published right away,
    /// with the template's condition count only.
    case createRemoteConfigCondition = "create_remote_config_condition"
    /// An existing condition edited in the rule builder was published right
    /// away, with the template's condition count only.
    case updateRemoteConfigCondition = "update_remote_config_condition"
    /// Growth flags / audiences published (flag `accountCategories`), with
    /// the counts of the document and the service (`kind`).
    case publishGrowthFlags = "publish_growth_flags"
    case sendCampaign = "send_campaign"
    case deleteCampaign = "delete_campaign"
    case addGooglePlayApp = "add_google_play_app"
    case removeGooglePlayApp = "remove_google_play_app"

    // MARK: Authenticator
    /// An import file was read (Add › Import from Bitwarden): `success`, or
    /// `failure` with `error_category` (`validation`: encrypted export or no
    /// code in it; `invalid_file`: not a Bitwarden export or unreadable).
    /// `kind` is the `AuthenticatorImportSource` raw value. Never the file
    /// name nor its content.
    case readAuthenticatorImport = "read_authenticator_import"
    /// The import preview's "Import N codes": `success` with `count` and
    /// `kind` (`AuthenticatorImportSource` raw value), or `failure` with
    /// `error_category` `storage`. Never an issuer, account or secret.
    case importAuthenticatorCodes = "import_authenticator_codes"

    // MARK: Code host CI writes
    /// Restart the failed jobs (GitHub, GitLab) or failed stages (Azure
    /// DevOps) of a CI run, after its confirmation. `success`, or `failure`
    /// with `error_category` (`forbidden` when the token only reads, with
    /// `error_code` `read_only` when that was known before the call). Always
    /// with `kind` (the host). Never a repository, run or branch name.
    case restartFailedJobs = "restart_failed_jobs"
    /// Restart every job of a CI run (same parameters).
    case restartAllJobs = "restart_all_jobs"
    /// Cancel a live CI run (same parameters).
    case cancelRun = "cancel_run"
    /// Run a workflow / pipeline by hand from the Runs sheet (same
    /// parameters, plus `count`: the inputs and variables sent). Never an
    /// input name or value.
    case runWorkflow = "run_workflow"

    // MARK: Pull request reviews
    /// A single line comment sent at once ("Send Now, Without a Review").
    /// `success`, or `failure` with `error_category` (`forbidden` when the
    /// token only reads, `error_code` `read_only` when known before the
    /// call; `validation` with `error_code` `action_rejected` /
    /// `head_changed` when the host refused). Always with `kind` (the host).
    /// Never a repository, path or comment text.
    case sendReviewComment = "send_review_comment"
    /// A reply to a conversation thread (same parameters).
    case replyReviewThread = "reply_review_thread"
    /// A review sent from the review sheet (same parameters, plus `verdict`
    /// (`comment`, `approve`, `request_changes`) and `count`: the pending
    /// comments sent with it). `validation` with `error_code`
    /// `own_pull_request` when Approve / Request changes hit your own pull
    /// request. Never the summary or a comment.
    case submitReview = "submit_review"
    /// A comment on the pull request itself, from the conversation's
    /// composer (same parameters as `send_review_comment`).
    case postGeneralComment = "post_general_comment"
    /// A pull request merged from the merge sheet (same parameters as
    /// `send_review_comment`, plus `method`: the merge method). `validation`
    /// with `error_code` `action_rejected` / `head_changed` when the host
    /// refused (blocked, a method not allowed, new commits). Never a branch
    /// name or the commit message.
    case mergePullRequest = "merge_pull_request"

    // MARK: Repository discovery writes
    /// Star or unstar a repository on GitHub / GitLab from its home, with
    /// `enabled` (starred after it). `success`, or `failure` with
    /// `error_category` (`forbidden` when the token only reads, `error_code`
    /// `read_only` when known before the call). Always with `kind` (the
    /// host). Never a repository name.
    case starRepository = "star_repository"
    /// Watch or stop watching a repository (same parameters).
    case watchRepository = "watch_repository"
    /// Fork a repository from the fork sheet, until it's ready (same
    /// parameters, plus `default_branch_only` on GitHub / GitLab). Never the
    /// destination or the fork's name.
    case forkRepository = "fork_repository"
    /// Link or unlink the repository to a StackConnect project from its
    /// home, with `enabled` (linked after it). Never a project name.
    case linkRepositoryProject = "link_repository_project"

    // MARK: Issue writes
    /// Create an issue / work item from the New Issue sheet, with `kind`
    /// (the host). `success`, or `failure` with `error_category`
    /// (`forbidden` when the token only reads, `error_code` `read_only` when
    /// known before the call). Never a title or a body.
    case createIssue = "create_issue"
    /// Check or uncheck a task of an issue's body (same parameters, plus
    /// `enabled`: checked after it).
    case toggleIssueTask = "toggle_issue_task"
    /// Close an issue / work item (same parameters, plus
    /// `close_reason`: `completed` or `not_planned`).
    case closeIssue = "close_issue"
    /// Reopen an issue / work item (same parameters).
    case reopenIssue = "reopen_issue"
    /// Comment on an issue / work item (same parameters). Never the text.
    case commentIssue = "comment_issue"

    // MARK: Tag and release creation (Code › Tags / Releases "+")
    /// Create a tag from New Tag, with `kind` (the host) and `mode`
    /// (`annotated` / `lightweight`). `success`, or `failure` with
    /// `error_category` (`forbidden` when the token only reads, `blocked`
    /// for a ruleset / protected tag / missing Create tag permission).
    /// Never the tag name or message.
    case createTag = "create_tag"
    /// Create a release from New Release (same parameters, `mode` `draft` /
    /// `prerelease` / `scheduled` / `published`). Never a title or notes.
    case createRelease = "create_release"
    /// Generate the notes of New Release (GitHub generate-notes, GitLab
    /// commits since the compared tag), with `kind`.
    case generateReleaseNotes = "generate_release_notes"

    // MARK: Repository settings
    /// A repository setting saved (a toggle, a picker, a sheet), with `kind`
    /// (the host) and `setting` (a fixed name: `wiki`, `merge_methods`,
    /// `visibility`…). `success`, or `failure` with `error_category`
    /// (`forbidden` when the token only reads or the role can't). Never a
    /// value typed by the person.
    case changeRepositorySetting = "change_repository_setting"
    /// A branch's protection / policies saved (`kind`).
    case saveBranchProtection = "save_branch_protection"
    /// A branch's protection / policies removed (`kind`).
    case removeBranchProtection = "remove_branch_protection"

    // MARK: Inbox writes (flag `codeFeed`)
    /// Mark an inbox item read / a To-Do done (a tap or the swipe), with
    /// `kind` (the host). `success`, or `failure` with `error_category`
    /// (`forbidden` when the token only reads). Never a title.
    case markInboxRead = "mark_inbox_read"
    /// "Read All" / "Mark All Done" (same parameters).
    case markAllInboxRead = "mark_all_inbox_read"
    /// Mute a GitHub thread from the swipe (same parameters).
    case muteInboxThread = "mute_inbox_thread"

    // MARK: Google Play releases
    /// A committed Google Play release change (`GooglePlayReleaseWriteViewModel`),
    /// with `kind` (`AnalyticsReleaseWriteKind`), `track` (`AnalyticsTrackKind`),
    /// `send_for_review` and `error_category` on failure. Never a release
    /// name, version code or custom track name.
    case releaseWrite = "release_write"
    /// Listing the bundles uploaded to Google Play (New Release sheet).
    case fetchBundles = "fetch_bundles"

    // MARK: First-launch onboarding (`Modules/Onboarding`)
    /// The profile's Home widgets were written (`kind`: profile or `none`, `count` widgets).
    case onboardingHomePreset = "onboarding_home_preset"
    /// The account wizard added an account (`kind`, `category`, `result`,
    /// `count`: the n-th account of that provider).
    case onboardingAccountConnected = "onboarding_account_connected"
    /// The first sync after a connection finished (`kind`, `result`,
    /// `duration_bucket`; on failure `error_category`, `failed_count`).
    case onboardingAccountSynced = "onboarding_account_synced"
    /// A project was saved (`count`, `section_count`, `from_suggestion`, `suggested_kept`,
    /// `has_description`, `name_edited_in_review`). Never the name or description text.
    case onboardingProjectCreated = "onboarding_project_created"
    /// The onboarding's app lock was turned on, or not (`result`: success /
    /// cancelled / failure, `kind`).
    case onboardingAppLockEnabled = "onboarding_app_lock_enabled"
    /// The onboarding closed (`result`: finished / skipped_projects /
    /// no_accounts, `profile`, `count` accounts, `project_count`, `app_lock`).
    case onboardingCompleted = "onboarding_completed"
    /// A purchase, restore or offer code of StackConnect Push ended
    /// (`result`, `kind`: monthly / yearly / offer_code / restore; on failure
    /// `error_category` and `error_code`, the store's error code). Never the code.
    case onboardingPushPurchase = "onboarding_push_purchase"
    /// The StackConnect Push subscription couldn't be reported to the push
    /// service (`result`: failure, `error_category`). Retried on the next
    /// launch; never the transaction or an id.
    case entitlementReportFailed = "entitlement_report_failed"
    /// The notification prompt was answered (`outcome`: allowed / denied).
    case onboardingPushPermission = "onboarding_push_permission"
    /// The onboarding started, once per presentation (`entry`: first_launch /
    /// reset / resumed, `offers_push`, `offers_app_lock`,
    /// `connect_steps`).
    case onboardingStarted = "onboarding_started"
    /// A step of the onboarding (or of its push pages) was left (`step`: the
    /// left step's screen name, `step_index`, `exit`: next / back / skip /
    /// swipe / wizard / completed, `step_duration_s`, `duration_bucket`, and
    /// the step's `page` / `category` / `kind`).
    case onboardingStepExit = "onboarding_step_exit"
    /// The app went to the background during the onboarding (`step`,
    /// `step_duration_s`, `total_duration_s`, `in_wizard`).
    case onboardingBackgrounded = "onboarding_backgrounded"
    /// The app came back to the onboarding (`step`, `away_bucket`).
    case onboardingResumed = "onboarding_resumed"
    /// Sent on the next launch: the previous onboarding never ended
    /// (`last_step`, `last_step_duration_bucket`, `total_duration_bucket`,
    /// `was_backgrounded`, `since_bucket`).
    case onboardingAbandoned = "onboarding_abandoned"
    /// The push paywall's plans were read from the App Store (`result`;
    /// on failure `error_category`, and the catalog's prices show).
    case onboardingPushProducts = "onboarding_push_products"
}

/// Result of an `AnalyticsAction`. Never carries error text: send an error
/// *category* as a separate typed parameter when needed.
enum AnalyticsResult: String, CaseIterable, Sendable {
    case success = "success"
    case failure = "failure"
    case cancelled = "cancelled"
    /// Deferred by the store (e.g. Ask to Buy): it may still complete later.
    case pending = "pending"
}
