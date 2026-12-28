import Foundation

/// Every trackable screen and notable sheet. The `rawValue` is the snake_case
/// `screen_name` sent with each event; keep it stable once shipped, since
/// dashboards key off it.
///
/// Grouped by module folder under `StackConnect/Modules` (and the onboarding /
/// DS screens under `Infra/DS`), so auditing coverage is a matter of reading
/// this list top to bottom.
enum AnalyticsScreen: String, CaseIterable, Sendable {

    // MARK: Home
    case home = "home"
    case customizeWidgets = "customize_widgets"
    /// The Today feed, root of the first tab and the split
    /// view's Dashboard.
    case today = "today"

    // MARK: Split view (iPad / Mac)
    /// Middle column of the In Review release queue (`RootReleaseQueue.inReview`).
    case releaseQueueInReview = "release_queue_in_review"
    /// Middle column of the Awaiting Release queue (`RootReleaseQueue.awaitingRelease`).
    case releaseQueueAwaitingRelease = "release_queue_awaiting_release"

    // MARK: Accounts
    /// The one accounts list (Home's accounts card and Settings › Accounts).
    case accountsList = "accounts_list"
    /// The connection engine of the account wizard (`AddAccountViewModel`):
    /// its save and Google sign-in events.
    case addAccount = "add_account"
    /// The paged "How It Works" guide: shown before the first account
    /// connection, or reopened from the account wizard (flag `accountConnectionGuide`).
    case connectionGuide = "connection_guide"
    /// "Sign in with Apple ID" (Add Account, or signing in again).
    case appleIdSignIn = "apple_id_sign_in"
    /// "How Your Password Is Used", opened from the trust panel of the
    /// email and password screen (flag `accountConnectionGuide`).
    case applePasswordUsage = "apple_password_usage"
    /// The "sign in again" prompt of an expired Apple ID session.
    case appleSessionExpired = "apple_session_expired"
    /// The account wizard (plan `unified-accounts.md`), one screen per step.
    case accountWizardType = "account_wizard_type"
    case accountWizardMethod = "account_wizard_method"
    case accountWizardCredentials = "account_wizard_credentials"
    case accountWizardCode = "account_wizard_code"
    case accountWizardItems = "account_wizard_items"
    case accountWizardReview = "account_wizard_review"
    case accountWizardDone = "account_wizard_done"

    /// The app-blocking account deletion screen (one account, or Settings ›
    /// "Delete All Accounts"): `kind` (provider) and `scope` (`one` / `all`).
    case accountDeletion = "account_deletion"

    // MARK: App lock
    /// The app lock screen (Settings › Security › Require Face ID).
    case appLock = "app_lock"

    // MARK: Authenticator
    /// The codes list (Authenticator tab / sidebar item).
    case authenticator = "authenticator"
    /// The Add sheet's option list.
    case authenticatorAdd = "authenticator_add"
    case authenticatorScanner = "authenticator_scanner"
    /// The setup key form (typed, confirming a scan, or editing a code).
    case authenticatorEntry = "authenticator_entry"
    case authenticatorDetail = "authenticator_detail"
    case authenticatorSettings = "authenticator_settings"
    /// The scanner in Google Authenticator export mode (Add › Import from
    /// Google Authenticator).
    case authenticatorImportScanner = "authenticator_import_scanner"
    /// The codes found by an import (Google Authenticator or Bitwarden).
    case authenticatorImportPreview = "authenticator_import_preview"
    /// The intro sheet of the Authenticator tab's first visit (how codes
    /// work, four pages).
    case authenticatorIntro = "authenticator_intro"

    // MARK: Projects
    /// The projects list (Home's Projects card, the split view's Projects item).
    case projects = "projects"
    /// One project: its items grouped by store.
    case projectDetail = "project_detail"
    /// Create or edit a project (name and linked items).
    case projectEditor = "project_editor"
    /// The "Link Items" picker of the project editor.
    case projectItemPicker = "project_item_picker"
    /// The project editor's "Project Icon" sheet (symbol, photo or app icon).
    case projectIconPicker = "project_icon_picker"
    /// The projects list's "Move to Group" sheet (pick, search or create a
    /// group for one project).
    case projectMoveToGroup = "project_move_to_group"
    /// The projects list's sheet that moves existing projects into an empty
    /// group (several at once).
    case projectMoveIntoGroup = "project_move_into_group"
    /// The intro sheet of the projects list's first visit (how projects
    /// work, three pages).
    case projectsIntro = "projects_intro"

    // MARK: Settings
    case settings = "settings"
    /// An account's settings (the gear of its content screen): status,
    /// info, provisioning tools, export and delete.
    case accountDetail = "account_detail"
    /// Settings › Accounts › an account › Credentials: the Keychain item.
    case accountCredentials = "account_credentials"
    case accountSettings = "account_settings"
    case exportAccount = "export_account"
    /// Settings › Backup › Export backup (flag `fullBackup`): the contents
    /// and password form, then the file created.
    case backupExport = "backup_export"
    /// Backup import (flag `fullBackup`): choose the file, then its
    /// password when it has one.
    case backupImport = "backup_import"
    /// Backup import: what the file holds and what to import.
    case backupImportPreview = "backup_import_preview"
    /// Backup import: what was imported and what needs attention.
    case backupImportResult = "backup_import_result"
    /// Backup export: the app-blocking progress while the file is made.
    case backupExportProgress = "backup_export_progress"
    /// Backup import: the app-blocking progress while the backup is written.
    case backupImportProgress = "backup_import_progress"
    case permissionPicker = "permission_picker"
    case appsPermissionPicker = "apps_permission_picker"
    case license = "license"
    case tipJar = "tip_jar"
    /// A support sheet shown at launch (`Modules/SupportSheet`), with `kind`
    /// (`SupportSheetKind` raw value) and `step` (1 or 2), once per step and
    /// presentation; step 1 adds `times_shown`, `shown_count` and
    /// `launch_count`.
    case supportSheet = "support_sheet"
    /// The account expiry sheet shown at launch (`Modules/AccountExpirySheet`),
    /// with `kind` (`expired`, `expiringSoon`) and `step` (1 or 2), once per
    /// step and presentation. Never the account's name or id.
    case accountExpirySheet = "account_expiry_sheet"
    /// Settings › Privacy › Audit and its screens (flag `networkAudit`).
    case networkAudit = "network_audit"
    case networkAuditDetail = "network_audit_detail"
    case networkAuditRetention = "network_audit_retention"
    case networkAuditExport = "network_audit_export"
    case networkAuditEventExport = "network_audit_event_export"
    /// Settings › Share usage analytics switched off: the sheet that explains
    /// what is collected before asking to confirm. Its Audit button reports
    /// `AnalyticsButton.networkAudit` on this screen.
    case analyticsOptOut = "analytics_opt_out"
    /// Settings › Push: the CI Live Activity's repositories.
    case pushSettings = "push_settings"
    /// Settings › Push › GitHub: the relay status, alert categories and
    /// GitHub repositories.
    case pushSettingsGitHub = "push_settings_github"
    /// Settings › Push › GitLab: the relay status, alert categories and
    /// GitLab repositories.
    case pushSettingsGitLab = "push_settings_gitlab"
    /// Settings › Push › Azure DevOps: the relay status, alert categories
    /// and Azure DevOps repositories.
    case pushSettingsAzureDevOps = "push_settings_azure_devops"
    /// Settings › Push › App Store Connect: the App Store Connect alert
    /// categories and apps.
    case pushSettingsAppStoreConnect = "push_settings_app_store_connect"
    /// Settings › Push › Google Play: the Google Play revenue alerts per
    /// account.
    case pushSettingsGooglePlay = "push_settings_google_play"
    /// Edit Project › Push: one row per provider of the project's items,
    /// each opening its push settings limited to those items.
    case projectPushSettings = "project_push_settings"

    // MARK: Apps
    case appList = "app_list"
    case archivedApps = "archived_apps"
    case appDetail = "app_detail"
    case createPlatform = "create_platform"
    case appInformation = "app_information"
    case contentRights = "content_rights"
    case appCategoryPicker = "app_category_picker"
    case ageRating = "age_rating"
    case appPrivacy = "app_privacy"
    case appPrivacyEdit = "app_privacy_edit"
    case appAccessibility = "app_accessibility"
    case appAccessibilityAddDeviceFamily = "app_accessibility_add_device_family"
    case appAccessibilityEdit = "app_accessibility_edit"
    case appHistory = "app_history"
    case appReviewInfo = "app_review_info"
    case manageLocalizations = "manage_localizations"
    case addLocalization = "add_localization"
    case editLocalization = "edit_localization"
    case screenshotPreview = "screenshot_preview"
    case screenshotResolution = "screenshot_resolution"
    case screenshotGrid = "screenshot_grid"
    case screenshotPage = "screenshot_page"

    // MARK: Versions & review
    case versionList = "version_list"
    case versionDetail = "version_detail"
    case versionPromotionalText = "version_promotional_text"
    case versionDescription = "version_description"
    case versionWhatsNew = "version_whats_new"
    case localizationPicker = "localization_picker"
    case phasedRelease = "phased_release"
    case versionRelease = "version_release"
    case buildPicker = "build_picker"
    case preSubmitChecklist = "pre_submit_checklist"
    case submissions = "submissions"
    case appReviewDetail = "app_review_detail"

    // MARK: Builds & TestFlight
    case platformBuilds = "platform_builds"
    /// Every build of an app across platforms, grouped by version (TestFlight → All Builds).
    case allBuilds = "all_builds"
    /// Crash reports sent by TestFlight testers (TestFlight → Crash Feedback).
    case testFlightCrashFeedback = "testflight_crash_feedback"
    /// Screenshots sent by TestFlight testers (TestFlight → Screenshot Feedback).
    case testFlightScreenshotFeedback = "testflight_screenshot_feedback"
    /// One crash feedback: comment, tester, device and the crash log.
    case testFlightCrashFeedbackDetail = "testflight_crash_feedback_detail"
    /// One screenshot feedback: comment, tester, device and the screenshots.
    case testFlightScreenshotFeedbackDetail = "testflight_screenshot_feedback_detail"

    // MARK: Subscription Offer Codes
    /// The subscriptions of an app and their offers (App Detail → Offer Codes).
    case offerCodes = "offer_codes"
    /// The new free offer form.
    case offerCodeCreate = "offer_code_create"
    /// One offer: its custom codes and one-time-use batches.
    case offerCodeDetail = "offer_code_detail"
    /// The new custom code form of an offer.
    case offerCodeCustomCodeCreate = "offer_code_custom_code_create"
    /// The one-time-use batch form of an offer.
    case offerCodeBatchCreate = "offer_code_batch_create"
    case availableBuilds = "available_builds"
    case buildDetail = "build_detail"
    case testFlight = "test_flight"
    case betaGroupDetail = "beta_group_detail"
    case createBetaGroup = "create_beta_group"
    case editBetaGroup = "edit_beta_group"
    case addTester = "add_tester"
    case internalTesterPicker = "internal_tester_picker"
    case submitBuildForReview = "submit_build_for_review"
    case betaGroupTesters = "beta_group_testers"
    case csvTesterImport = "csv_tester_import"
    case betaAppReviewInfo = "beta_app_review_info"

    // MARK: Certificates, Identifiers & Profiles
    case certificatesList = "certificates_list"
    case certificateDetail = "certificate_detail"
    case createCertificate = "create_certificate"
    case identifiersList = "identifiers_list"
    case identifierDetail = "identifier_detail"
    case createBundleId = "create_bundle_id"
    case addCapability = "add_capability"
    case profilesList = "profiles_list"
    case profileDetail = "profile_detail"
    case createProfile = "create_profile"
    case devicesList = "devices_list"
    case deviceDetail = "device_detail"
    case createDevice = "create_device"
    case importDevices = "import_devices"

    // MARK: Users
    case userAccess = "user_access"
    case inviteUser = "invite_user"
    case userDetail = "user_detail"
    case userRoleEditor = "user_role_editor"
    case userResourcesEditor = "user_resources_editor"
    case userVisibleAppsEditor = "user_visible_apps_editor"
    case userPermissions = "user_permissions"

    // MARK: Analytics reports (App Store Connect)
    case analyticsDashboard = "analytics_dashboard"
    case analyticsReports = "analytics_reports"
    case analyticsReportDetail = "analytics_report_detail"
    case analyticsReportFiles = "analytics_report_files"

    // MARK: Ratings & Reviews
    case ratingsReviews = "ratings_reviews"
    case allReviews = "all_reviews"
    case reviewDetail = "review_detail"
    case reviewReply = "review_reply"
    case replyTemplates = "reply_templates"
    case replyTemplateForm = "reply_template_form"

    // MARK: Code hosts
    /// A GitHub, GitLab or Azure DevOps account's repositories.
    case codeRepositoryList = "code_repository_list"
    /// A code host account's archived repositories (unarchive).
    case archivedCodeRepositories = "archived_code_repositories"
    /// The repositories a code host account's token reaches that are not in
    /// its scope (import one).
    case notImportedCodeRepositories = "not_imported_code_repositories"
    /// Code navigation: a repository's home (selected branch, latest run,
    /// menu, recent commits).
    case codeRepositoryHome = "code_repository_home"
    /// Code navigation: a repository's branches (Yours / Active / All).
    case codeBranches = "code_branches"
    /// Code navigation: a repository's tags (pick one, or its commits).
    case codeTags = "code_tags"
    /// Repository home extras (plan `code-repositories-and-feed.md`): a
    /// repository's releases (GitHub, GitLab).
    case codeReleases = "code_releases"
    /// Repository home extras: one release (notes, assets, tag).
    case codeReleaseDetail = "code_release_detail"
    /// Repository home extras: a repository's contributors (GitHub, GitLab).
    case codeContributors = "code_contributors"
    /// Code browser: a repository directory at a branch or tag.
    case codeFiles = "code_files"
    /// Code browser: one file's content.
    case codeFile = "code_file"
    /// Repository home extras: a repository's README in full.
    case codeReadme = "code_readme"
    /// Code navigation: the commits of a branch, grouped by day.
    case codeCommits = "code_commits"
    /// Code navigation: a repository's open pull / merge requests.
    case codePullRequests = "code_pull_requests"
    /// Pull request reviews: one pull / merge
    /// request (header, checks, reviewers, description, conversation).
    case codePullRequestDetail = "code_pull_request_detail"
    /// Pull request reviews: a pull request's changed files (viewed marks,
    /// comment counts).
    case codePullRequestFiles = "code_pull_request_files"
    /// Pull request reviews: the diff of one changed file of a pull request,
    /// with its line comments.
    case codePullRequestFileDiff = "code_pull_request_file_diff"
    /// Pull request reviews: the review sheet (pending comments, summary,
    /// verdict, Submit).
    case codePullRequestReview = "code_pull_request_review"
    /// Pull request reviews: the merge sheet (readiness, method, commit
    /// message, delete branch, Merge).
    case codePullRequestMerge = "code_pull_request_merge"
    /// Code navigation: one commit (message, checks, changed files).
    case codeCommitDetail = "code_commit_detail"
    /// Code navigation: the diff of one changed file of a commit.
    case codeFileDiff = "code_file_diff"
    /// Code navigation: a repository's CI runs (All / Failed / Running /
    /// Mine), optionally of one branch or commit.
    case codeRuns = "code_runs"
    /// Code navigation: the Runs screen's sheet that
    /// runs a workflow / pipeline by hand (workflow, branch, inputs).
    case codeRunWorkflow = "code_run_workflow"
    /// Code navigation: "This token only reads",
    /// shown when a CI action needs write access the token lacks.
    case codeReadOnlyToken = "code_read_only_token"
    /// Repository discovery writes: the fork sheet
    /// (destination, name, default branch only, creating, created).
    case codeFork = "code_fork"
    /// Repository discovery writes: the repository home's Add to Project
    /// sheet.
    case codeRepositoryProjects = "code_repository_projects"
    /// Issues (plan `code-repositories-and-feed.md`
    /// phase 5): a repository's issues / work items with the Open, Assigned
    /// to me, Mine and Closed chips.
    case codeIssues = "code_issues"
    /// Issues: one issue / work item (state, tasks, labels, body,
    /// sub-issues, comments, close / reopen).
    case codeIssueDetail = "code_issue_detail"
    /// Issues: the New Issue / New Work Item sheet.
    case codeNewIssue = "code_new_issue"
    /// Tags: the New Tag sheet (every host).
    case codeNewTag = "code_new_tag"
    /// Releases: the New Release wizard (GitHub, GitLab; the empty state on
    /// Azure DevOps), with `step` on each step.
    case codeNewRelease = "code_new_release"
    /// Repository Settings (repository home "…" › Repository Settings):
    /// the host's settings, saved as they change.
    case codeRepositorySettings = "code_repository_settings"
    /// Repository Settings: a sheet (`kind`: `merge_methods`, `protection`,
    /// `visibility`, `text`, `topics`, `default_branch`, `branch_policies`).
    case codeRepositorySettingsSheet = "code_repository_settings_sheet"
    /// Feed (flag `codeFeed`, plan `code-repositories-and-feed.md` phase
    /// 6): an account's Activity and Notifications / To-Do / Pending.
    case codeFeed = "code_feed"
    /// Feed: the commits of one push and the head commit's CI.
    case codePush = "code_push"
    /// The local notification saying a deployment review from a push action
    /// or the Live Activity was refused for a missing permission: its "Ask an
    /// Admin" action (no screen view: it's a notification).
    case deploymentReviewNotice = "deployment_review_notice"
    /// One CI run opened from Today: jobs and the failing step's last lines.
    case pipelineRunDetail = "pipeline_run_detail"
    /// One delivery opened from Today: push → CI → store, read only.
    case deliveryTracker = "delivery_tracker"
    /// One app's revenue: the revenue alerts this device received.
    case revenue = "revenue"
    /// Every Activity card of Today, grouped by day ("See all").
    case todayActivity = "today_activity"
    /// A Now widget's full list ("See all · N"), sent with `kind`.
    case nowWidgetList = "now_widget_list"
    /// The Widgets gallery of Now (add / remove widgets, live previews).
    case nowWidgets = "now_widgets"

    // MARK: Firebase
    case firebaseProjectList = "firebase_project_list"
    case firebaseProjectDetail = "firebase_project_detail"
    case firebaseAppList = "firebase_app_list"
    case firebaseAppDetail = "firebase_app_detail"
    case createFirebaseApp = "create_firebase_app"
    case remoteConfig = "remote_config"
    case remoteConfigConditions = "remote_config_conditions"
    case remoteConfigAddCondition = "remote_config_add_condition"
    case remoteConfigEditCondition = "remote_config_edit_condition"
    case remoteConfigCreateParameter = "remote_config_create_parameter"
    case remoteConfigParameterDetail = "remote_config_parameter_detail"
    /// Remote Config's published versions.
    case remoteConfigVersions = "remote_config_versions"
    /// What a published version changed.
    case remoteConfigVersionDetail = "remote_config_version_detail"
    /// A long value of a version, or its change line by line.
    case remoteConfigValueDiff = "remote_config_value_diff"
    /// A published version's whole template, read-only.
    case remoteConfigVersionContents = "remote_config_version_contents"
    case remoteConfigVersionParameter = "remote_config_version_parameter"
    /// Everything that differs between two published versions.
    case remoteConfigComparison = "remote_config_comparison"
    /// One change of the comparison, whole.
    case remoteConfigChangeDetail = "remote_config_change_detail"
    /// Choosing the version to compare with.
    case remoteConfigVersionPicker = "remote_config_version_picker"
    case messaging = "messaging"
    case newCampaign = "new_campaign"

    // MARK: Growth (flag `accountCategories`)
    /// The unified Growth screens (plan `unified-account-categories.md`),
    /// shown instead of the Firebase project screens while the flag is ON.
    case growthProjectList = "growth_project_list"
    case growthProjectDetail = "growth_project_detail"
    case growthFlags = "growth_flags"
    case growthFlagDetail = "growth_flag_detail"
    case growthFlagEdit = "growth_flag_edit"
    case growthAudiences = "growth_audiences"
    case growthAudienceEdit = "growth_audience_edit"
    case growthMetrics = "growth_metrics"

    // MARK: Stores (flag `accountCategories`)
    /// The unified Stores screens (App Store Connect and Google Play), shown
    /// instead of the per-store app screens while the flag is ON.
    case storeAppList = "store_app_list"
    case storeAppDetail = "store_app_detail"
    case storeReleases = "store_releases"
    case storeReleaseDetail = "store_release_detail"
    case storeBuilds = "store_builds"
    case storeTesterGroups = "store_tester_groups"
    case storeListings = "store_listings"
    case storeListingDetail = "store_listing_detail"
    case teamMembers = "team_members"
    case teamMemberDetail = "team_member_detail"

    // MARK: Google Play
    case googlePlayAppList = "google_play_app_list"
    case googlePlayArchivedApps = "google_play_archived_apps"
    case addGooglePlayApp = "add_google_play_app"
    case googlePlayUsers = "google_play_users"
    case googlePlayUserDetail = "google_play_user_detail"
    case googlePlayInviteUser = "google_play_invite_user"
    case googlePlayAppPermissions = "google_play_app_permissions"
    case googlePlayAccessExpiry = "google_play_access_expiry"
    case googlePlayAppDetail = "google_play_app_detail"
    case googlePlayAppInfo = "google_play_app_info"
    case googlePlayStoreListings = "google_play_store_listings"
    case googlePlayStoreListingDetail = "google_play_store_listing_detail"
    case googlePlayTracks = "google_play_tracks"
    case googlePlayReleaseDetail = "google_play_release_detail"
    case googlePlayNewRelease = "google_play_new_release"
    case googlePlayPromoteRelease = "google_play_promote_release"
    case googlePlayBundlePicker = "google_play_bundle_picker"
    case googlePlayRollout = "google_play_rollout"
    case googlePlayReviewChecklist = "google_play_review_checklist"

    // MARK: Onboarding & shared DS screens
    /// The welcome sheet the onboarding replaced: no longer sent, kept so
    /// the raw value is never reused.
    case welcome = "welcome"
    case onboarding = "onboarding"
    case releaseNotes = "release_notes"
    case feedback = "feedback"
    case importTutorial = "import_tutorial"

    // MARK: First-launch onboarding (`Modules/Onboarding`)
    /// Welcome pages 1–3 (`page` parameter).
    case onboardingWelcome = "onboarding_welcome"
    /// "What do you do?": the profile that picks the Home's widgets.
    case onboardingProfile = "onboarding_profile"
    /// A connect loop (`category` code / stores / growth; `returning=true`
    /// when back from the account wizard).
    case onboardingConnect = "onboarding_connect"
    /// The account wizard opened from the onboarding (`kind`,
    /// `source=onboarding`). The wizard's own steps keep their screens.
    case accountWizard = "account_wizard"
    /// What Projects are.
    case onboardingProjects = "onboarding_projects"
    case onboardingProjectSuggestions = "onboarding_project_suggestions"
    case onboardingProjectName = "onboarding_project_name"
    case onboardingProjectItems = "onboarding_project_items"
    /// One store's (or Code's) items by company, pushed from Link Items (`kind`).
    case onboardingProjectItemsProvider = "onboarding_project_items_provider"
    case onboardingProjectReview = "onboarding_project_review"
    case onboardingProjectCreated = "onboarding_project_created"
    /// The onboarding's last step: turn on the app lock (`kind`: face_id /
    /// touch_id / optic_id / passcode).
    case onboardingAppLock = "onboarding_app_lock"

    // MARK: Onboarding push pages (`Modules/PushOnboarding`)
    /// The three pages that explain push (`page` 1–3, `profile`).
    case onboardingPush = "onboarding_push"
    /// The subscription offer, or "Already subscribed" (`trial`, `subscribed`).
    case onboardingPushPaywall = "onboarding_push_paywall"
    /// "Allow notifications" (`source`: purchase / offer_code / subscribed).
    case onboardingPushPermission = "onboarding_push_permission"
    /// "Choose what sends alerts": Settings › Push's rows (the same
    /// screens), then Done.
    case onboardingPushConfigure = "onboarding_push_configure"
}
