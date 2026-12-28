import Foundation

/// Tap identifiers sent as `button_name` with `button_tap` events. Generic
/// names (`save`, `delete`, `cancel`, …) are reused across screens because
/// `screen_name` disambiguates them. Keep raw values snake_case and stable once
/// shipped.
enum AnalyticsButton: String, CaseIterable, Sendable {

    // MARK: Generic
    case add = "add"
    case cancel = "cancel"
    case close = "close"
    case confirmDelete = "confirm_delete"
    case copy = "copy"
    case delete = "delete"
    case done = "done"
    case edit = "edit"
    case export = "export"
    case ok = "ok"
    case paste = "paste"
    case save = "save"
    case seeMore = "see_more"
    case selectAll = "select_all"
    case selectNone = "select_none"
    case tryAgain = "try_again"
    case select = "select"
    case create = "create"
    case remove = "remove"
    case confirmRemove = "confirm_remove"
    case invite = "invite"
    case back = "back"
    case `continue` = "continue"
    case download = "download"
    case next = "next"
    case loadMore = "load_more"
    /// "Share Error" on a full-screen / inline error or an error alert.
    case shareError = "share_error"
    /// "Ask an Admin" on a code host permission error: shares a message
    /// asking a manager or admin to grant the permission (never sent to
    /// analytics; `kind` and `permission` only).
    case sharePermissionRequest = "share_permission_request"
    /// Skips the rest of a paged guide (the connection guide).
    case skip = "skip"
    /// Adds a rule ("and") to a condition being built (Remote Config).
    case addRule = "add_rule"

    // MARK: Home
    case customizeWidgets = "customize_widgets"
    /// Today: the "All apps and accounts" row or toolbar
    /// button, opening the Apps Home.
    case allAppsAndAccounts = "all_apps_and_accounts"
    case dismissAgreementsBanner = "dismiss_agreements_banner"
    case shareAgreementsRequest = "share_agreements_request"
    case reviewAgreements = "review_agreements"
    /// The Home "support the project" card (or its Support button) was tapped.
    case openTipCard = "open_tip_card"
    /// The Home "support the project" card was closed.
    case dismissTipCard = "dismiss_tip_card"
    /// The Home empty state (no accounts yet): "Connect an Account", which
    /// opens the account wizard at its Type step.
    case homeEmptyAddAccount = "home_empty_add_account"
    /// The Home "sign in again" banner, with several expired sign-ins: open
    /// the list to choose one. (With one, its button tracks `signInAgain`.)
    case chooseSignInAgain = "choose_sign_in_again"
    /// The Home "sign in again" banner was closed (until the next launch).
    case dismissSignInAgainBanner = "dismiss_sign_in_again_banner"
    /// The Home banner (or its list) of an Apple ID whose automatic sign-in
    /// is waiting for the two-factor code Apple sent: type it.
    case enterCode = "enter_code"
    case widgetApp = "widget_app"
    case widgetReview = "widget_review"
    /// A Firebase Analytics Home widget: opens its project's dashboard.
    case widgetAnalytics = "widget_analytics"
    /// The Running Pipelines widget: a running or queued CI run, opening
    /// its run detail.
    case widgetPipelineRun = "widget_pipeline_run"
    case appleProvider = "apple_provider"
    case firebaseProvider = "firebase_provider"
    case googlePlayProvider = "google_play_provider"
    case githubProvider = "github_provider"
    case gitlabProvider = "gitlab_provider"
    case azureDevOpsProvider = "azure_devops_provider"

    // MARK: Settings
    case settings = "settings"
    case accounts = "accounts"
    case github = "github"
    case license = "license"
    case supportProject = "support_project"
    case deleteAllAccounts = "delete_all_accounts"
    case confirmDeleteAllAccounts = "confirm_delete_all_accounts"
    /// The account deletion screen: the link to a repository's webhook
    /// settings, for a webhook that couldn't be removed (`kind`: provider).
    case openWebhookSettings = "open_webhook_settings"
    /// Settings › Privacy › Audit row, and the entry points inside the Audit.
    case networkAudit = "network_audit"
    case networkAuditRetention = "network_audit_retention"
    case networkAuditExport = "network_audit_export"
    case networkAuditEventExport = "network_audit_event_export"
    /// Settings › Push row.
    case pushSettings = "push_settings"
    /// Settings › Push › GitHub row.
    case pushSettingsGitHub = "push_settings_github"
    /// Settings › Push › GitLab row.
    case pushSettingsGitLab = "push_settings_gitlab"
    /// Settings › Push › Azure DevOps row.
    case pushSettingsAzureDevOps = "push_settings_azure_devops"
    /// Settings › Push › App Store Connect row.
    case pushSettingsAppStoreConnect = "push_settings_app_store_connect"
    /// Settings › Push › Google Play row.
    case pushSettingsGooglePlay = "push_settings_google_play"
    /// Edit Project › Push: the push settings of the project's items.
    case projectPush = "project_push"
    /// Repository Settings › Push: the push settings of the repository.
    case repositoryPush = "repository_push"
    /// An app detail's "…" menu › Push: the push settings of the app.
    case appPush = "app_push"
    /// Settings › Push › Subscription: "Manage Subscription", Apple's
    /// manage subscriptions sheet.
    case pushSubscriptionManage = "push_subscription_manage"
    /// Settings › Push › Subscription, no subscription found: "Restore
    /// Purchases".
    case pushSubscriptionRestore = "push_subscription_restore"
    /// Settings › Push › a store or code host without an account: the empty
    /// state's "Connect … Account" (`kind`: the provider), tracked on that
    /// screen; it opens the account wizard on the provider.
    case pushSettingsConnectAccount = "push_settings_connect_account"
    /// Settings › Open iOS Settings: the app's page in the iOS Settings app.
    case openSystemSettings = "open_system_settings"
    /// The usage analytics opt-out sheet (`AnalyticsScreen.analyticsOptOut`):
    /// analytics stay on, the sheet closes.
    case keepAnalyticsOn = "keep_analytics_on"
    /// The usage analytics opt-out sheet: analytics turned off. Tracked
    /// before turning them off, so it is still sent.
    case turnOffAnalytics = "turn_off_analytics"

    // MARK: Tip jar
    case purchaseTip = "purchase_tip"
    /// A support sheet's step 2 primary (Contribute on GitHub, Open on
    /// GitHub, Rate on the App Store, See Plans, Send a Tip), with `kind`
    /// and `step`. Its Continue (step 1) and Not Now (step 2) report
    /// `continue` / `not_now` with the same parameters.
    case supportSheetPrimary = "support_sheet_primary"

    // MARK: Accounts
    case account = "account"
    case addAccount = "add_account"
    /// Add Account: the primary "Sign in with Google" button (Play, Firebase).
    case signInWithGoogle = "sign_in_with_google"
    /// Add Account: switch to the service account JSON form (advanced path).
    case useServiceAccount = "use_service_account"
    /// Add Account: back from the JSON form to "Sign in with Google".
    case useGoogleSignIn = "use_google_sign_in"
    /// Add Account: ask Google again for the scopes left unticked.
    case grantMissingAccess = "grant_missing_access"
    /// Remote Config / Analytics of a Google sign-in account: ask Google for
    /// the extra permission the screen needs.
    case grantGoogleAccess = "grant_google_access"
    /// A Firebase screen whose Google sign-in expired or was revoked, or the
    /// Home "sign in again" banner (Apple ID or Google): sign in again with
    /// the same account.
    case signInAgain = "sign_in_again"
    /// Add Account (App Store Connect): open "Sign in with Apple ID", and its
    /// primary button on the Apple ID and password screen.
    case signInWithAppleId = "sign_in_with_apple_id"
    /// Apple ID sign-in: submit the two-factor code.
    case submitCode = "submit_code"
    /// Apple ID sign-in: text the code to a trusted phone instead.
    case sendSms = "send_sms"
    /// Apple ID sign-in: (de)select a team to add.
    case toggleTeam = "toggle_team"
    /// Apple ID sign-in: open appleid.apple.com (the Apple ID needs action).
    case openAppleIdWebsite = "open_apple_id_website"
    /// Apple ID sign-in: type a password instead of the one saved on the device.
    case useDifferentPassword = "use_different_password"
    /// Apple ID sign-in: "Save password on this device" turned on / off.
    case savePasswordOn = "save_password_on"
    case savePasswordOff = "save_password_off"
    /// The expired Apple ID session prompt: dismiss it for now.
    case notNow = "not_now"
    /// Add Account's method chooser: the API key card (App Store Connect).
    /// The other cards report `use_apple_id_sign_in`, `use_google_sign_in`
    /// and `use_service_account` (see `connectionMethodButton(for:)`).
    case useApiKey = "use_api_key"
    /// The account wizard's Method step: the "Team API Key" card (App Store
    /// Connect; the API key split by kind, see `wizardMethodButton(for:)`).
    case useTeamKey = "use_team_key"
    /// The account wizard's Method step: the "Individual API Key" card.
    case useIndividualKey = "use_individual_key"
    /// Add Account's method chooser: the "Sign in with email and password"
    /// card (App Store Connect).
    case useAppleIdSignIn = "use_apple_id_sign_in"
    /// The account wizard's API key Credentials step (App Store Connect,
    /// flag `appleIdSignIn` ON): "No computer nearby? Use email and
    /// password" switched the method in place.
    case switchToEmailPassword = "switch_to_email_password"
    /// The account wizard's cancel rescue prompt ("Don't have a key at
    /// hand?", after `rescue_shown`): "Use Email and Password". Its "Cancel
    /// Anyway" reports the usual `cancel` with `has_input` and `attempts`.
    case rescueAccepted = "rescue_accepted"
    /// Add Account (method chooser or form): reopens the connection guide.
    case howItWorks = "how_it_works"
    /// The email and password screen's trust panel: opens "How Your Password
    /// Is Used".
    case howPasswordIsUsed = "how_password_is_used"
    /// Opens the open-source repository on GitHub (connection guide, "How
    /// Your Password Is Used").
    case sourceCode = "source_code"
    /// Opens one source file on GitHub ("How Your Password Is Used").
    case sourceFile = "source_file"
    /// Opens StackConnect's privacy policy (connection guide, "How Your
    /// Password Is Used").
    case privacyPolicy = "privacy_policy"
    case createNew = "create_new"
    /// The account wizard's done screen: back to the accounts list.
    case viewInList = "view_in_list"
    /// The account wizard's done screen: start again at the account type.
    case addAnotherAccount = "add_another_account"
    case editName = "edit_name"
    case certificates = "certificates"
    case identifiers = "identifiers"
    case devices = "devices"
    case profiles = "profiles"

    // MARK: Account import / export
    case importAccount = "import_account"
    case howToImport = "how_to_import"
    case importFile = "import_file"
    case decrypt = "decrypt"
    case confirmImport = "confirm_import"
    case reimport = "reimport"
    case editPermission = "edit_permission"
    case togglePermission = "toggle_permission"
    case selectApps = "select_apps"
    case toggleApp = "toggle_app"
    /// The account wizard's Repositories step (code hosts): one repository
    /// ticked or unticked.
    case toggleRepository = "toggle_repository"
    /// The account wizard's code host Credentials step: the host's token page.
    case tokenPage = "token_page"
    /// The account wizard's code host Credentials step: copies the address of
    /// the host's token page (never sent).
    case copyTokenPage = "copy_token_page"
    // MARK: Key file tutorials (account wizard Credentials step)
    // Each console link of the "how to create the key" tutorials, and its
    // "Copy Link" (the address is never sent).
    /// Firebase: Settings › Service accounts (through the project picker).
    case tutorialFirebaseServiceAccounts = "tutorial_firebase_service_accounts"
    case copyTutorialFirebaseServiceAccounts = "copy_tutorial_firebase_service_accounts"
    /// Firebase caption: the Google Analytics Data API in Google Cloud.
    case tutorialAnalyticsDataAPI = "tutorial_analytics_data_api"
    case copyTutorialAnalyticsDataAPI = "copy_tutorial_analytics_data_api"
    /// Google Play: the Play Developer Reporting API in Google Cloud.
    case tutorialPlayReportingAPI = "tutorial_play_reporting_api"
    case copyTutorialPlayReportingAPI = "copy_tutorial_play_reporting_api"
    /// Google Play: IAM & Admin › Service Accounts in Google Cloud.
    case tutorialGCPServiceAccounts = "tutorial_gcp_service_accounts"
    case copyTutorialGCPServiceAccounts = "copy_tutorial_gcp_service_accounts"
    /// Google Play: Play Console › Users and permissions.
    case tutorialPlayUsersPermissions = "tutorial_play_users_permissions"
    case copyTutorialPlayUsersPermissions = "copy_tutorial_play_users_permissions"
    /// App Store Connect (team keys): Integrations › App Store Connect API.
    case tutorialASCAPIKeys = "tutorial_asc_api_keys"
    case copyTutorialASCAPIKeys = "copy_tutorial_asc_api_keys"
    /// App Store Connect (individual keys): Users and Access › People.
    case tutorialASCPeople = "tutorial_asc_people"
    case copyTutorialASCPeople = "copy_tutorial_asc_people"
    /// A tutorial's own "Import .json file" / "Import .p8 file" step button,
    /// apart from the key field's `.importFile`.
    case tutorialImportFile = "tutorial_import_file"
    /// "How to import?" opened from the account wizard: "Choose File" on its
    /// last step (closes the guide, then opens the `.scexport` picker).
    case importTutorialChooseFile = "import_tutorial_choose_file"
    /// The code host token steps: "Paste the token" on the last step (the
    /// token is never sent).
    case tutorialPasteToken = "tutorial_paste_token"
    /// The code host token field: its paste icon (the token is never sent).
    case pasteToken = "paste_token"
    /// The code host token field: the eye that shows or hides the token.
    case revealToken = "reveal_token"

    // MARK: Code hosts
    /// A repository row of a code host account.
    case repository = "repository"
    /// The latest pipeline run of a repository (opens it on the host).
    case pipelineRun = "pipeline_run"
    /// An open pull / merge request: opens its detail.
    case pullRequest = "pull_request"
    /// "Open on GitHub / GitLab / Azure DevOps" of a repository.
    case openRepository = "open_repository"
    /// A job of a CI run (the run detail): selects it.
    case pipelineJob = "pipeline_job"
    /// "Open in GitHub / GitLab / Azure DevOps" of a CI run.
    case openPipelineRun = "open_pipeline_run"
    /// The CI stage of the delivery tracker: opens the run detail.
    case deliveryRun = "delivery_run"
    /// "Open in TestFlight" of a ready delivery (the build in the app).
    case openTestFlightBuild = "open_testflight_build"
    /// "Open in Firebase" of an App Distribution delivery.
    case openFirebaseConsole = "open_firebase_console"
    /// "Open in GitHub / GitLab / Azure DevOps" of a pull / merge request
    /// (its comments screen, the pull request detail's toolbar).
    case openPullRequest = "open_pull_request"
    /// The host filter of All activity (All, GitHub, GitLab, Azure DevOps),
    /// with `provider` (the account type, or `all`).
    case activityHostFilter = "activity_host_filter"
    /// The checks row of a pull request's comments screen (its source
    /// branch's latest CI run) and the pull request detail's checks card
    /// (the run detail for one run, the Runs list of the head commit for
    /// several).
    case pullRequestChecks = "pull_request_checks"
    /// Code navigation: the repository home's branch row (opens Branches).
    case switchBranch = "switch_branch"
    /// Code navigation: "View Run" of the repository home's run card (the
    /// run detail).
    case viewRun = "view_run"
    /// Code navigation: the repository home's Commits row.
    case codeCommits = "code_commits"
    /// Code navigation: the repository home's Branches row.
    case codeBranches = "code_branches"
    /// Code navigation: the repository home's Pull / Merge Requests row.
    case codePullRequests = "code_pull_requests"
    /// Code navigation: the repository home's Tags row (opens Tags).
    case codeTags = "code_tags"
    /// Code navigation: a tag row of Tags (selects it, back to the
    /// repository home).
    case codeTag = "code_tag"
    /// Code navigation: "View Commits" of a tag (Tags swipe / context menu).
    case tagCommits = "tag_commits"
    /// Code navigation: a commit row (recent commits, Commits).
    case codeCommit = "code_commit"
    /// Code navigation: a branch row of Branches (selects it, back to the
    /// repository home).
    case codeBranch = "code_branch"
    /// Code navigation: "View Commits" of a branch (Branches swipe /
    /// context menu).
    case branchCommits = "branch_commits"
    /// Code navigation: the Branches segment, with `kind` (`yours`,
    /// `active`, `all`).
    case branchFilter = "branch_filter"
    /// Pull request reviews: the pull request list's filter chip, with
    /// `kind` (`all`, `to_review`, `mine`).
    case pullRequestFilter = "pull_request_filter"
    /// Pull request reviews: the pull request detail's segment, with `tab`
    /// (`overview`, `conversation`).
    case pullRequestTab = "pull_request_tab"
    /// Repository home extras (plan `code-repositories-and-feed.md`): the
    /// Releases row (opens Releases).
    case codeReleases = "code_releases"
    /// Repository home extras: a release row of Releases (its detail).
    case codeRelease = "code_release"
    /// Repository home extras: the release detail's tag row (the tag's
    /// commits).
    case codeReleaseTag = "code_release_tag"
    /// Repository home extras: "Read All" / "Show Less" of a release's
    /// notes.
    case releaseNotesToggle = "release_notes_toggle"
    /// Repository home extras: a release asset (its download, in the
    /// browser).
    case releaseAsset = "release_asset"
    /// Repository home extras: the Contributors row (opens Contributors).
    case codeContributors = "code_contributors"
    /// Repository home: the branch card's Code row (the code browser).
    case codeFiles = "code_files"
    /// Repository home: "Fork of owner/name" (opens the original repository).
    case codeForkParent = "code_fork_parent"
    /// Code browser: a folder or file row.
    case codeFileEntry = "code_file_entry"
    /// Code browser: "Open on GitHub / GitLab / Azure DevOps" of a file
    /// that can't be previewed, or of the folder.
    case openFileOnHost = "open_file_on_host"
    /// Repository home extras: a contributor row (their host profile).
    case codeContributor = "code_contributor"
    /// Repository home extras: "Read Full README" (the README screen).
    case readFullReadme = "read_full_readme"
    /// Repository discovery writes: the repository
    /// home's Star / Watch / Fork / Project action buttons.
    case starRepository = "star_repository"
    case watchRepository = "watch_repository"
    case forkRepository = "fork_repository"
    case repositoryProject = "repository_project"
    /// The fork sheet's destination row (account, organization, group or
    /// project), with `kind` (`CodeForkDestination.Kind`).
    case forkDestination = "fork_destination"
    /// The fork sheet's "Default Branch Only" switch, with `enabled`.
    case forkDefaultBranchOnly = "fork_default_branch_only"
    /// The fork sheet's Create Fork (and Try Again after a failure).
    case createFork = "create_fork"
    /// The fork sheet's "Open Fork" (the fork's repository home).
    case openFork = "open_fork"
    /// The Add to Project sheet's project row (links or unlinks).
    case repositoryProjectRow = "repository_project_row"
    /// Issues: the repository home's Issues / Work
    /// items row.
    case codeIssues = "code_issues"
    /// Issues: a row of the list, or a sub-issue of the detail (the issue).
    case codeIssue = "code_issue"
    /// Issues: the list's "+" (the New Issue sheet).
    case newIssue = "new_issue"
    /// New Issue: the Markdown toolbar's Bold, Code and Task List.
    case issueMarkdownBold = "issue_markdown_bold"
    case issueMarkdownCode = "issue_markdown_code"
    case issueMarkdownTaskList = "issue_markdown_task_list"
    /// New Issue: "Open Issue" on the created state.
    case openCreatedIssue = "open_created_issue"
    /// Tags: the list's "+" (the New Tag sheet; on Azure DevOps its menu's
    /// New Tag).
    case codeNewTag = "code_new_tag"
    /// Releases: the list's "+" (the New Release wizard; on Azure DevOps the
    /// Tags menu's New Release, its empty state).
    case codeNewRelease = "code_new_release"
    /// Repository home: "Repository Settings" in the "…" menu.
    case codeRepositorySettings = "code_repository_settings"
    /// Repository Settings: a row that opens a sheet (name, description,
    /// merge methods, protection, visibility…).
    case repositorySettingRow = "repository_setting_row"
    /// Repository Settings: "Open Settings on …", a ruleset row, "Ask for
    /// Access".
    case openRepositorySettingsOnWeb = "open_repository_settings_on_web"
    /// Repository Settings: "Try Again" on a load or save error.
    case retryRepositorySetting = "retry_repository_setting"
    /// New Tag / New Release: a version chip (Patch, Minor, Major), with
    /// `kind` (the bump).
    case tagVersionSuggestion = "tag_version_suggestion"
    /// New Tag: "Create Release with This Tag" on the created state.
    case createReleaseWithTag = "create_release_with_tag"
    /// New Release, Azure DevOps: "Create Annotated Tag" on the empty state.
    case createAnnotatedTag = "create_annotated_tag"
    /// New Release, GitLab: "Add Link" (the file link sheet).
    case addReleaseLink = "add_release_link"
    /// New Release, GitHub: "Attach Binaries on GitHub".
    case attachReleaseBinaries = "attach_release_binaries"
    /// New Release: "Open Release" on the published state.
    case openCreatedRelease = "open_created_release"
    /// Feed (flag `codeFeed`): the bell of the account repository list.
    case codeFeedBell = "code_feed_bell"
    /// Feed: the Activity / Notifications segment, with `tab`.
    case codeFeedTab = "code_feed_tab"
    /// Feed: a chip, with `filter` (its raw value).
    case codeFeedFilter = "code_feed_filter"
    /// Feed: an Activity row, with `kind` (the event kind).
    case codeFeedEvent = "code_feed_event"
    /// Feed: an inbox row, with `kind` (the reason).
    case codeInboxItem = "code_inbox_item"
    /// Push: "Compare" (the range on the host).
    case pushCompare = "push_compare"
    /// Repository home extras: the header's website link.
    case repositoryWebsite = "repository_website"
    /// Pull request reviews: the pull request detail's "Files Changed" row.
    case pullRequestFiles = "pull_request_files"
    /// Pull request reviews: a diff line tapped (opens the comment
    /// composer).
    case reviewLineComment = "review_line_comment"
    /// Pull request reviews: the composer's "Send Now, Without a Review".
    case sendCommentNow = "send_comment_now"
    /// Pull request reviews: the composer's "Add to Review" (kept pending
    /// on the device).
    case addToReview = "add_to_review"
    /// Pull request reviews: a thread's Reply (opens the composer).
    case replyThread = "reply_thread"
    /// Pull request reviews: a pending comment's Edit / Delete.
    case editPendingComment = "edit_pending_comment"
    case deletePendingComment = "delete_pending_comment"
    /// Pull request reviews: a changed file's Viewed toggle, with `viewed`.
    case fileViewed = "file_viewed"
    /// Pull request reviews: the review sheet's Submit, with `verdict`
    /// (`comment`, `approve`, `request_changes`). (The sheet opens with
    /// `review`, tracked on the detail, files or diff screen.)
    case submitReview = "submit_review"
    /// Pull request reviews: a verdict picked in the review sheet, with
    /// `verdict`.
    case reviewVerdict = "review_verdict"
    /// Pull request reviews: the conversation composer's Send.
    case sendGeneralComment = "send_general_comment"
    /// Pull request reviews: the pull request detail's Merge (opens the
    /// merge sheet).
    case merge = "merge"
    /// Pull request reviews: a merge method picked in the merge sheet, with
    /// `method` (`merge`, `squash`, `rebase`, `rebase_merge`,
    /// `fast_forward`).
    case mergeMethod = "merge_method"
    /// Pull request reviews: the merge sheet's "Delete Branch" switch, with
    /// `enabled`.
    case deleteBranch = "delete_branch"
    /// Pull request reviews: the merge sheet's Merge, with `method`.
    case confirmMerge = "confirm_merge"
    /// Code navigation: the commit detail's and the run detail's SHA button
    /// (copies the full SHA, never sent).
    case copySha = "copy_sha"
    /// Code navigation: the run detail's Branch button (copies the branch
    /// name, never sent).
    case copyBranch = "copy_branch"
    /// Code navigation: the commit detail's checks card (the run detail
    /// when there is one run, else the commit on its host).
    case commitChecks = "commit_checks"
    /// Code navigation: "Open on GitHub / GitLab / Azure DevOps" of a commit
    /// (commit detail toolbar, a diff the app can't show).
    case openCommit = "open_commit"
    /// Code navigation: a changed file of the commit detail (opens its diff).
    case openFile = "open_file"
    /// Code navigation: the diff's next / previous file (wrapping around).
    case nextFile = "next_file"
    case previousFile = "previous_file"
    /// Code navigation: the diff's "Wrap Lines" toggle, with `enabled`.
    case wrapLines = "wrap_lines"
    /// Code navigation: the diff's "Only Changes" toggle, with `enabled`.
    case onlyChanges = "only_changes"
    /// Code navigation: the repository home's Runs / Pipelines row.
    case codeRuns = "code_runs"
    /// Code navigation: Commits' "Runs of This Branch" (the branch's runs).
    case branchRuns = "branch_runs"
    /// Code navigation: a run of the Runs list (opens the run detail).
    case codeRun = "code_run"
    /// Code navigation: the Runs filter chip, with `kind` (`all`, `failed`,
    /// `running`, `mine`).
    case runFilter = "run_filter"
    /// Code navigation: "Restart Failed" (run
    /// detail, repository home's latest run): opens its confirmation, or
    /// the "This token only reads" sheet.
    case restartFailedJobs = "restart_failed_jobs"
    /// "Restart All" (run detail).
    case restartAllJobs = "restart_all_jobs"
    /// "Cancel Run" (run detail, live runs).
    case cancelRun = "cancel_run"
    /// The Runs screen's "Run" button (the run sheet).
    case runWorkflow = "run_workflow"
    /// The run sheet's "Run on <branch>".
    case startRun = "start_run"
    /// The run sheet's "Add Variable" (GitLab, Azure DevOps).
    case addVariable = "add_variable"
    /// The run sheet's remove-variable button.
    case removeVariable = "remove_variable"
    /// "Update Token" (the "This token only reads" sheet, account detail
    /// of a code host account): the wizard replacing the token.
    case updateToken = "update_token"
    case togglePasswordVisibility = "toggle_password_visibility"
    case generatePassword = "generate_password"
    /// Settings › Backup: the Export backup row.
    case exportBackup = "export_backup"
    /// Backup export: "Protect with password" switched (on or off).
    case toggleBackupPassword = "toggle_backup_password"
    /// Backup export's missing credentials alert: export without the
    /// accounts that have none.
    case exportWithoutMissing = "export_without_missing"
    /// Backup export's missing credentials alert: open the account to
    /// connect it again.
    case reconnectAccount = "reconnect_account"
    /// Settings › Backup: the Import backup row.
    case importBackup = "import_backup"
    /// Backup import: "Choose File" (the file picker).
    case chooseBackupFile = "choose_backup_file"
    /// Backup import: "Open" on the password screen.
    case openBackup = "open_backup"
    /// Backup import: "Another File" (wrong password, forgot password).
    case anotherBackupFile = "another_backup_file"
    /// Backup import: "Forgot Password".
    case forgotBackupPassword = "forgot_backup_password"
    /// Backup import: "Connect Accounts Manually" (forgot password sheet).
    case connectAccountsManually = "connect_accounts_manually"
    /// Backup import: a `.scexport` was picked, "Import the Account".
    case importAccountFile = "import_account_file"
    /// Backup import: a newer backup, "Open the App Store".
    case openAppStore = "open_app_store"
    /// Backup import preview: Replace / Keep both / Skip of an account
    /// already here (`choice`).
    case backupConflictChoice = "backup_conflict_choice"
    /// Backup import result: "Allow Notifications".
    case allowNotifications = "allow_notifications"
    case copyPassword = "copy_password"
    /// Settings › Accounts › an account: opens Credentials (the Keychain item).
    case accountCredentials = "account_credentials"
    /// Settings › Accounts › an account: opens its provider's push settings,
    /// scrolled to the account.
    case accountPushSettings = "account_push_settings"
    /// Credentials: shows a masked secret (`kind`: the field, never the value).
    case revealSecret = "reveal_secret"
    /// Credentials: copies a secret (`kind`: the field, never the value).
    case copySecret = "copy_secret"

    // MARK: Apps
    case app = "app"
    case accountSettings = "account_settings"
    case editDeveloperId = "edit_developer_id"
    case saveDeveloperId = "save_developer_id"
    case accessExpiry = "access_expiry"
    case preset = "preset"
    case inviteUser = "invite_user"
    case archive = "archive"
    case unarchive = "unarchive"
    case favorite = "favorite"
    case archivedApps = "archived_apps"
    /// A code host account's "Not Imported Repositories" row.
    case notImportedRepositories = "not_imported_repositories"
    /// "Import" on a repository not in the account's scope.
    case importRepository = "import_repository"
    /// "Stop Importing" on one of the account's repositories (opens the
    /// confirmation).
    case stopImportingRepository = "stop_importing_repository"

    // MARK: App Detail
    case appInformation = "app_information"
    case submissions = "submissions"
    case history = "history"
    case appPrivacy = "app_privacy"
    case appAccessibility = "app_accessibility"
    case ratingsReviews = "ratings_reviews"
    case analytics = "analytics"
    /// The footer of the disabled Analytics row (an App Store Connect account
    /// added with email and password, `AccountFeature.analyticsReports`):
    /// "Add an API Key", the account wizard's team API key form.
    case addApiKey = "add_api_key"
    case testFlight = "test_flight"
    case resolutionCenter = "resolution_center"
    case createPlatform = "create_platform"

    // MARK: Revenue
    /// App Detail / Google Play App Detail: the Revenue row.
    case revenue = "revenue"
    /// Revenue screen: Today / 7 Days.
    case revenueRange = "revenue_range"
    /// Revenue screen: a kind's tile (filters the list).
    case revenueTile = "revenue_tile"
    /// Revenue screen: "Show All" (clears the tile filter).
    case revenueShowAll = "revenue_show_all"
    /// Revenue screen: a row (opens its detail).
    case revenueEvent = "revenue_event"
    /// Revenue screen, alerts off: "Turn On Revenue Alerts" (the account's
    /// push settings).
    case turnOnRevenueAlerts = "turn_on_revenue_alerts"

    // MARK: App Information / Privacy / Accessibility
    case localizations = "localizations"
    case localization = "localization"
    case category = "category"
    case contentRights = "content_rights"
    case ageRating = "age_rating"
    case viewOnAppStore = "view_on_app_store"
    case manageDataCollection = "manage_data_collection"
    case declaration = "declaration"
    case deviceFamily = "device_family"
    case publish = "publish"

    // MARK: Versions
    case version = "version"
    case seeAll = "see_all"
    case submitForReview = "submit_for_review"
    case confirmSubmit = "confirm_submit"
    case release = "release"
    case confirmRelease = "confirm_release"
    case reject = "reject"
    case confirmReject = "confirm_reject"
    case cancelReview = "cancel_review"
    case confirmCancelReview = "confirm_cancel_review"
    case cancelSubmission = "cancel_submission"
    case confirmCancelSubmission = "confirm_cancel_submission"
    case completePhasedRelease = "complete_phased_release"
    case confirmCompletePhasedRelease = "confirm_complete_phased_release"
    case build = "build"
    case screenshots = "screenshots"
    case promotionalText = "promotional_text"
    case appDescription = "app_description"
    case whatsNew = "whats_new"
    case appReviewInfo = "app_review_info"
    case releaseOptions = "release_options"
    case releaseType = "release_type"
    case phasedRelease = "phased_release"
    case usePhasedRelease = "use_phased_release"
    case releaseImmediately = "release_immediately"
    case pausePhasedRelease = "pause_phased_release"
    case resumePhasedRelease = "resume_phased_release"
    case manageSubmissions = "manage_submissions"

    // MARK: Screenshots
    case device = "device"
    case screenshotSet = "screenshot_set"
    case screenshot = "screenshot"
    case downloadAll = "download_all"

    // MARK: Submissions / App Review
    case submission = "submission"
    case discard = "discard"
    case confirmDiscard = "confirm_discard"
    case resubmit = "resubmit"
    case confirmResubmit = "confirm_resubmit"
    case openAppStoreConnect = "open_app_store_connect"

    // MARK: TestFlight / Builds
    case betaGroup = "beta_group"
    /// TestFlight's "All Builds" entry (opens `AnalyticsScreen.allBuilds`).
    case allBuilds = "all_builds"
    /// TestFlight's "Crash Feedback" entry (opens `AnalyticsScreen.testFlightCrashFeedback`).
    case crashFeedback = "crash_feedback"
    /// TestFlight's "Screenshot Feedback" entry (opens `AnalyticsScreen.testFlightScreenshotFeedback`).
    case screenshotFeedback = "screenshot_feedback"
    /// A feedback row of a feedback list (opens its detail).
    case feedbackItem = "feedback_item"
    /// "Load Crash Log" on a crash feedback.
    case loadCrashLog = "load_crash_log"
    /// "Share Logs (.zip)" on a crash feedback (detail menu, list row).
    case shareLogs = "share_logs"
    /// "Share All (.zip)" on a screenshot feedback (detail menu, list row).
    case shareAll = "share_all"

    // MARK: Subscription Offer Codes
    /// App Detail's "Offer Codes" row (opens `AnalyticsScreen.offerCodes`).
    case offerCodes = "offer_codes"
    /// "New Offer" (opens `AnalyticsScreen.offerCodeCreate`).
    case newOffer = "new_offer"
    /// An offer row (opens `AnalyticsScreen.offerCodeDetail`).
    case offerCodeItem = "offer_code_item"
    /// "New Custom Code" on an offer.
    case newCustomCode = "new_custom_code"
    /// "Generate One-Time Codes" on an offer.
    case generateOneTimeCodes = "generate_one_time_codes"
    /// Shares a custom code with its redemption link.
    case shareOfferCode = "share_offer_code"
    /// Shares the codes of a one-time-use batch as a CSV file.
    case shareBatchCodes = "share_batch_codes"
    /// "Deactivate" on an offer, a custom code or a batch (asks first).
    case deactivate = "deactivate"
    /// Confirms a deactivation.
    case confirmDeactivate = "confirm_deactivate"
    /// Share the screenshot on screen (feedback gallery, full-screen viewer).
    case shareScreenshot = "share_screenshot"
    case expire = "expire"
    case confirmExpire = "confirm_expire"
    case addBuild = "add_build"
    case testInformation = "test_information"
    case testers = "testers"
    case resendInvite = "resend_invite"
    case confirmResendInvite = "confirm_resend_invite"

    // MARK: Certificates / Identifiers / Profiles / Devices
    case certificate = "certificate"
    case revoke = "revoke"
    case confirmRevoke = "confirm_revoke"
    case identifier = "identifier"
    case addCapability = "add_capability"
    case removeCapability = "remove_capability"
    case profile = "profile"
    case registerDevice = "register_device"
    case importDevices = "import_devices"
    case register = "register"
    case toggleStatus = "toggle_status"

    // MARK: Users
    case user = "user"
    case filter = "filter"
    case toggleRole = "toggle_role"
    case editRole = "edit_role"
    case editAccess = "edit_access"
    case editVisibleApps = "edit_visible_apps"
    case permissions = "permissions"

    // MARK: Analytics reports
    case enableApi = "enable_api"
    /// A Firebase permission error: opens the project's IAM page in the
    /// Google Cloud console.
    case openIam = "open_iam"
    /// A Google Analytics permission error: opens Google Analytics.
    case openGoogleAnalytics = "open_google_analytics"
    /// The Share button next to a Google console link (Enable API, IAM, …):
    /// shares the link with a teammate (`kind`: `ConsoleLink.Kind`; never
    /// the URL).
    case shareLink = "share_link"
    case report = "report"
    case hide = "hide"
    case hiddenSection = "hidden_section"
    case enableReports = "enable_reports"
    case reactivate = "reactivate"
    case files = "files"
    case share = "share"

    // MARK: Ratings & Reviews / Reply templates
    case review = "review"
    case reply = "reply"
    case sort = "sort"
    case send = "send"
    case replyTemplates = "reply_templates"
    case template = "template"

    // MARK: Projects
    /// Home's Projects card.
    case projects = "projects"
    /// The project editor's "Link Items" row.
    case linkItems = "link_items"
    /// An item of a project, opening its own screen.
    case projectItem = "project_item"
    /// Unfavorites a project's item (favoriting reuses `favorite`).
    case unfavorite = "unfavorite"
    /// "Keep Editing" in a "Discard Changes?" alert (the Link Items picker,
    /// the Remote Config screen).
    case keepEditing = "keep_editing"
    /// The projects list's empty state button.
    case createProject = "create_project"
    /// An empty group's "Move Existing Project…" (projects list): the picker
    /// of the projects in other groups.
    case moveExistingProjects = "move_existing_projects"
    /// The project editor's "Change Icon" (or its icon preview): opens the
    /// Project Icon sheet.
    case changeProjectIcon = "change_project_icon"
    /// A segment of the Project Icon sheet (`tab`: `symbol`, `photo`, `app`).
    case projectIconTab = "project_icon_tab"
    /// The Project Icon sheet's "Choose from Library".
    case choosePhoto = "choose_photo"
    /// The Project Icon sheet's "Take Photo".
    case takePhoto = "take_photo"

    // MARK: Firebase / Google Play
    case project = "project"
    case apps = "apps"
    case remoteConfig = "remote_config"
    case messaging = "messaging"
    case parameter = "parameter"
    /// Remote Config history: reads the version list again after a version
    /// expired.
    case reloadList = "reload_list"
    /// Remote Config history: a long value, or its whole diff.
    case openValue = "open_value"
    /// Remote Config history: a version's whole template.
    case viewContents = "view_contents"
    /// Remote Config history: the version a rollback went back to.
    case openVersion = "open_version"
    /// Remote Config history: turns on the choice of two versions; compares
    /// them; compares one with the current one; chooses the other one.
    case selectVersions = "select_versions"
    case compareVersions = "compare_versions"
    case compareWithCurrent = "compare_with_current"
    case chooseVersion = "choose_version"
    /// Remote Config history: the version published after / before.
    case newerVersion = "newer_version"
    case olderVersion = "older_version"
    /// Remote Config history: the diff of two templates' JSON.
    case viewJSONDiff = "view_json_diff"
    case duplicate = "duplicate"

    // Growth (flag `accountCategories`)
    case flags = "flags"
    case flag = "flag"
    case audiences = "audiences"
    case audience = "audience"
    case metrics = "metrics"
    case showArchived = "show_archived"
    case hideArchived = "hide_archived"

    // Stores (flag `accountCategories`)
    case releases = "releases"
    case builds = "builds"
    case team = "team"
    case teamMember = "team_member"
    case testerGroup = "tester_group"
    /// Opens the store's own app page (App Store Connect / Google Play detail).
    case storePage = "store_page"
    /// Opens the store's own release screen, where its actions live.
    case manageRelease = "manage_release"
    /// Opens the store's own users screen (invite, developer ID).
    case manageUsers = "manage_users"
    case editListing = "edit_listing"
    case editMember = "edit_member"
    case addDeveloperId = "add_developer_id"

    // MARK: Ratings & Reviews
    case showAllRatings = "show_all_ratings"

    // MARK: Users (Google Play)
    case addApp = "add_app"
    case removeAppAccess = "remove_app_access"

    // MARK: Google Play app & releases
    case storeListings = "store_listings"
    case storeListing = "store_listing"
    case tracks = "tracks"
    case appDetails = "app_details"
    case seeAllTracks = "see_all_tracks"
    case openPlayConsole = "open_play_console"
    case newRelease = "new_release"
    case stagedRollout = "staged_rollout"
    case rollOut = "roll_out"
    case increaseRollout = "increase_rollout"
    case haltRollout = "halt_rollout"
    case resumeRollout = "resume_rollout"
    case releaseToAll = "release_to_all"
    case promote = "promote"
    /// A Play app's website / email / phone link (App Details).
    case contact = "contact"
    case promoVideo = "promo_video"

    // MARK: First-launch onboarding (`Modules/Onboarding`)
    /// Next / Get started on a welcome page (`page`).
    case onboardingNext = "onboarding_next"
    /// Skip, on any onboarding screen (`scope`: intro / step / project).
    case onboardingSkip = "onboarding_skip"
    case onboardingBack = "onboarding_back"
    /// "Already a user: restore from a backup" on welcome page 1 (flag
    /// `fullBackup`): opens the backup import flow.
    case onboardingRestoreBackup = "onboarding_restore_backup"
    /// A profile tile (`kind`: developer / marketing / manager / support / admin / other).
    case onboardingProfile = "onboarding_profile"
    /// A provider of a connect loop (`kind`, `category`).
    case onboardingConnectProvider = "onboarding_connect_provider"
    /// The account wizard closed without an account (`kind`).
    case onboardingWizardCancel = "onboarding_wizard_cancel"
    /// Continue / Not now / Next of a step (`kind`, `category` + `count`, or `step`).
    case onboardingContinue = "onboarding_continue"
    case onboardingCreateProject = "onboarding_create_project"
    case onboardingProjectsLater = "onboarding_projects_later"
    /// "Connect an account" on the Projects step without accounts.
    case onboardingConnectFirst = "onboarding_connect_first"
    case onboardingGoHome = "onboarding_go_home"
    /// The app lock step's "Turn On Face ID" (`kind`).
    case onboardingAppLockEnable = "onboarding_app_lock_enable"
    /// The app lock step's "Not now" (`kind`).
    case onboardingAppLockLater = "onboarding_app_lock_later"
    /// A product suggestion (`count` items).
    case onboardingProjectSuggestion = "onboarding_project_suggestion"
    /// "Build one myself".
    case onboardingProjectScratch = "onboarding_project_scratch"
    /// An item checked or unchecked (`kind`, `selected`, `suggested`,
    /// `section`: suggested / manual / provider, where the row was).
    case onboardingProjectItem = "onboarding_project_item"
    /// A store (or Code) row of Link Items, opening its items (`kind`, `count` items).
    case onboardingProjectProvider = "onboarding_project_provider"
    /// Select all / Deselect all of a company on a store's items (`kind`, `selected`).
    case onboardingProjectSelectAll = "onboarding_project_select_all"
    case onboardingProjectCreate = "onboarding_project_create"
    case onboardingProjectAnother = "onboarding_project_another"
    /// Retry on an account row whose first sync failed (`kind`, `attempts`:
    /// the retries of that account so far, bucketed `1`, `2`, `3+`).
    case onboardingSyncRetry = "onboarding_sync_retry"

    // MARK: Onboarding push pages (`Modules/PushOnboarding`)
    /// A plan of the paywall (`kind`: monthly / yearly).
    case onboardingPushPlan = "onboarding_push_plan"
    /// Start the free trial / Subscribe (`kind`, `trial`).
    case onboardingPushSubscribe = "onboarding_push_subscribe"
    case onboardingPushRestore = "onboarding_push_restore"
    /// The paywall's "Not now": push is left out, the onboarding goes on.
    case onboardingPushNotNow = "onboarding_push_not_now"
    /// "Redeem Code": the App Store's offer code sheet.
    case onboardingPushRedeem = "onboarding_push_redeem"
    case onboardingPushAllow = "onboarding_push_allow"
}

extension AnalyticsButton {
    /// The provider card / picker row for `provider`.
    static func providerButton(for provider: ProviderType) -> AnalyticsButton {
        switch provider {
        case .apple: return .appleProvider
        case .firebase: return .firebaseProvider
        case .googlePlay: return .googlePlayProvider
        case .github: return .githubProvider
        case .gitlab: return .gitlabProvider
        case .azureDevOps: return .azureDevOpsProvider
        }
    }

    /// The method chooser card of `method` (Add Account). Google sign-in and
    /// the service account reuse the names of the in-form switch they replace.
    static func wizardMethodButton(for method: AccountWizardMethod) -> AnalyticsButton? {
        switch method {
        case .teamApiKey:       return .useTeamKey
        case .individualApiKey: return .useIndividualKey
        case .scexportFile, .accessToken: return nil
        case .appleIdSignIn, .googleSignIn, .serviceAccount:
            return method.connectionMethod.map(connectionMethodButton(for:))
        }
    }

    /// The method chooser card of `method` (Add Account). Google sign-in and
    /// the service account reuse the names of the in-form switch they replace.
    static func connectionMethodButton(for method: AccountConnectionMethod) -> AnalyticsButton {
        switch method {
        case .apiKey:         return .useApiKey
        case .appleIdSignIn:  return .useAppleIdSignIn
        case .googleSignIn:   return .useGoogleSignIn
        case .serviceAccount: return .useServiceAccount
        }
    }
}
