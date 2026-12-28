import SwiftUI

enum HomeRoute: Hashable {
    /// The Apps Home (accounts and customizable widgets) pushed from Today
    ///: "All apps and accounts".
    case allAppsAndAccounts
    /// An account's settings (status, info, provisioning tools, Account
    /// Settings, Credentials, Push Notifications, export, delete): from
    /// the gear of its content screen, the `manage` deep link and the split
    /// view's account item.
    case accountDetail(AccountModel)
    case license
    /// Settings › Backup (flag `fullBackup`): the backup screens.
    case backup(BackupRoute)
    case tipJar
    /// Settings › Privacy › Audit (flag `networkAudit`), opening on
    /// `initialFilter` (`.all` from the Settings row and deep links).
    case networkAudit(initialFilter: NetworkAuditFilter = .all)
    case networkAuditEvent(NetworkAuditEventSummary)
    case networkAuditRetention
    /// Settings › Push: live CI runs per repository.
    case pushSettings
    /// Settings › Push › GitHub: the GitHub push settings.
    case pushSettingsGitHub
    /// Settings › Push › GitLab: the GitLab push settings.
    case pushSettingsGitLab
    /// Settings › Push › Azure DevOps: the Azure DevOps push settings.
    case pushSettingsAzureDevOps
    /// Settings › Push › App Store Connect: the App Store Connect alerts and
    /// apps.
    case pushSettingsAppStoreConnect
    /// Settings › Push › Google Play: the Google Play revenue alerts.
    case pushSettingsGooglePlay
    /// Settings › Accounts › an account › Push Notifications: its provider's
    /// push settings, scrolled to the account.
    case accountPushSettings(AccountPushSettingsDestination, accountId: String)
    /// A provider's push settings limited to some items: Repository
    /// Settings › Push, an app detail's "…" › Push, or a row of a project's
    /// push settings.
    case scopedPushSettings(ScopedPushSettingsDestination)
    /// An Authenticator code's detail.
    case authenticatorAccount(id: UUID)
    /// Settings › Authenticator.
    case authenticatorSettings
    case accountSettings(AccountModel)
    /// Settings › Accounts › an account › Credentials: the Keychain item.
    case accountCredentials(AccountModel)
    case certificatesList(AccountModel)
    case createCertificate(AccountModel)
    case certificateDetail(certificate: CertificateModel, account: AccountModel)
    case profilesList(AccountModel)
    case createProfile(AccountModel)
    case profileDetail(profile: ProvisioningProfileModel, account: AccountModel)
    case identifiersList(AccountModel)
    case identifierDetail(bundleId: BundleIdentifierModel, account: AccountModel)
    case devicesList(AccountModel)
    case deviceDetail(device: DeviceModel, account: AccountModel)
    case importDevices(AccountModel)
    /// The unified accounts list (every store, grouped, searchable).
    /// From Home's accounts card and from Settings › Accounts.
    case accountsList
    /// The projects list: Home's Projects card.
    case projectsList
    /// One project, by id: its items grouped by store.
    case stackProject(id: UUID)
    case appList(AccountModel)
    case firebaseProjectList(AccountModel)
    case firebaseProjectDetail(project: FirebaseProjectModel, account: AccountModel)
    case firebaseAppList(project: FirebaseProjectModel, account: AccountModel)
    case remoteConfig(project: FirebaseProjectModel, account: AccountModel)
    case analyticsDashboard(project: FirebaseProjectModel, account: AccountModel)
    case messaging(project: FirebaseProjectModel, account: AccountModel)
    /// Growth screens (flag `accountCategories`): the unified project detail,
    /// flags, audiences and metrics of a Growth project.
    case growthProjectDetail(project: GrowthProject, account: AccountModel)
    case growthFlags(project: GrowthProject, account: AccountModel)
    case growthAudiences(project: GrowthProject, account: AccountModel)
    case growthMetrics(project: GrowthProject, account: AccountModel)
    /// Stores screens (flag `accountCategories`): the unified app detail and
    /// its sections, for App Store Connect and Google Play alike.
    case storeAppDetail(app: StoreApp, account: AccountModel)
    case storeReleases(app: StoreApp, account: AccountModel)
    case storeReleaseDetail(release: StoreRelease, app: StoreApp, account: AccountModel)
    case storeBuilds(app: StoreApp, account: AccountModel)
    case storeTesterGroups(app: StoreApp, account: AccountModel)
    case storeListings(app: StoreApp, account: AccountModel)
    case storeListingDetail(listing: StoreListing, app: StoreApp, account: AccountModel)
    /// The account's team; `app` narrows it to the members who reach it.
    case teamMembers(account: AccountModel, app: StoreApp?)
    case teamMemberDetail(member: TeamMember, account: AccountModel)
    /// The store's own users screen (invite, edit, Google Play developer ID).
    case storeUsers(AccountModel)
    case googlePlayAppList(AccountModel)
    /// A code host account's repositories (GitHub, GitLab, Azure DevOps).
    case codeRepositoryList(AccountModel)
    /// One repository: the repository home (branch, run card, menu, recent
    /// commits; `CodeRepositoryDetailViewFactory`).
    case codeRepositoryDetail(repository: CodeRepository, account: AccountModel)
    /// Code navigation: a repository's branches;
    /// picking one sets `selection`, the home's ref, and pops back.
    case codeBranches(repository: CodeRepository, account: AccountModel, selection: CodeRefSelection)
    /// Code navigation: a repository's tags; picking one sets `selection`,
    /// the home's ref, and pops back.
    case codeTags(repository: CodeRepository, account: AccountModel, selection: CodeRefSelection)
    /// Repository home extras (plan `code-repositories-and-feed.md`): a
    /// repository's releases, newest first, paged (GitHub, GitLab).
    case codeReleases(repository: CodeRepository, account: AccountModel)
    /// Repository home extras: one release (notes, files, tag).
    case codeReleaseDetail(release: CodeRelease, repository: CodeRepository, account: AccountModel)
    /// Repository home extras: a repository's contributors (GitHub, GitLab).
    case codeContributors(repository: CodeRepository, account: AccountModel)
    /// Repository home "…" › Repository Settings (GitHub, GitLab, Azure
    /// DevOps): the repository's settings, saved as they change.
    case codeRepositorySettings(repository: CodeRepository, account: AccountModel)
    /// Code browser: the directory at `path` ("" for the root) of `ref`.
    case codeFiles(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String)
    /// Code browser: the file at `path` of `ref`.
    case codeFile(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String)
    /// Repository home extras: a repository's README in full.
    /// `account` and `ref` load its relative images (`docs/shot.png`) at
    /// the branch or tag shown; without them only absolute images load.
    case codeReadme(readme: CodeReadme, repository: CodeRepository, account: AccountModel? = nil, ref: CodeRef? = nil)
    /// Issues (plan `code-repositories-and-feed.md`
    /// phase 5): a repository's issues / work items, by chip, paged.
    case codeIssues(repository: CodeRepository, account: AccountModel)
    /// Issues: one issue / work item by `number`; `issue` is the row it was
    /// opened from (shown until the detail answers), `nil` for a sub-issue.
    case codeIssueDetail(number: Int, issue: CodeIssue?, repository: CodeRepository, account: AccountModel)
    /// Code navigation: the commits of one branch or tag, grouped by day,
    /// paged.
    case codeCommits(repository: CodeRepository, account: AccountModel, ref: CodeRef)
    /// Code navigation: a repository's open pull / merge requests.
    case codePullRequests(repository: CodeRepository, account: AccountModel)
    /// Pull request reviews: one pull / merge
    /// request (header, checks, reviewers, description, conversation);
    /// `pull` is the row (or Today card) it was opened from.
    /// `focus`: from the Feed, scrolled to a comment or with the review
    /// sheet open.
    case codePullRequestDetail(pull: CodePullRequest, repository: CodeRepository, account: AccountModel,
                               focus: CodePullRequestDetailFocus = .none)
    /// Pull request reviews: the changed files of a pull request read by
    /// its detail (viewed marks, comment counts).
    case codePullRequestFiles(review: CodeLoadedPullRequest)
    /// Pull request reviews: the diff of one changed file (`path`) with its
    /// line comments, cycling through the pull request's other files.
    case codePullRequestFileDiff(review: CodeLoadedPullRequest, path: String)
    /// Code navigation: one commit (message, checks, changed files);
    /// `branch` is the branch it was reached from, when known.
    case codeCommitDetail(commit: CodeCommit, repository: CodeRepository, account: AccountModel, branch: String?)
    /// Code navigation: the diff of one file of a loaded commit (`path`),
    /// cycling through the commit's other files.
    case codeFileDiff(commit: CodeLoadedCommit, path: String, repository: CodeRepository, account: AccountModel)
    /// Code navigation: a repository's CI runs, filtered, paged; `scope`
    /// narrows them to a branch and / or a commit.
    /// `filter`: the chip it opens on (the Feed's "CI failed": Failed).
    case codeRuns(repository: CodeRepository, account: AccountModel, scope: CodeRunsScope, filter: CodeRunsFilter = .all)
    /// A code host account's archived repositories (unarchive).
    case archivedCodeRepositories(AccountModel)
    /// The repositories a code host account's token reaches that are not in
    /// its scope (import).
    case notImportedCodeRepositories(AccountModel)
    /// One CI run: jobs, failing step excerpt (Today).
    /// `jobId`: the job opened first (the Feed's failing job).
    case pipelineRunDetail(run: CodePipelineRun, repository: CodeRepository, account: AccountModel, jobId: String? = nil)
    /// The Feed (flag `codeFeed`, plan `code-repositories-and-feed.md`
    /// phase 6): an account's Activity and Notifications / To-Do / Pending.
    case codeFeed(AccountModel)
    /// Feed: the commits of one push and the head commit's CI.
    case codePush(reference: CodePushReference, repository: CodeRepository, account: AccountModel)
    /// One delivery: push → CI → store, read only (Today).
    case deliveryTracker(delivery: Delivery, account: AccountModel)
    /// One app's revenue: the App Detail's and the
    /// Google Play App Detail's Revenue rows, the revenue alerts' link.
    case revenue(RevenueTarget)
    /// Every Activity card of Today, grouped by day, with a host filter
    ///.
    case todayActivity(newSince: Date?)
    /// A Now widget's full list ("See all · N").
    case nowWidgetList(kind: NowWidgetKind, newSince: Date?)
    /// The CI runs Now's Pipelines number counts.
    case nowPipelineRuns
    case googlePlayAppDetail(app: GooglePlayAppItem, account: AccountModel)
    case googlePlayStoreListings(app: GooglePlayAppItem, account: AccountModel)
    case googlePlayStoreListingDetail(listing: GooglePlayStoreListingModel, isDefaultLanguage: Bool)
    case googlePlayTracks(app: GooglePlayAppItem, account: AccountModel)
    case googlePlayReleaseDetail(app: GooglePlayAppItem, account: AccountModel, track: String, release: GooglePlayReleaseModel)
    case googlePlayAppInfo(app: GooglePlayAppItem, account: AccountModel)
    case googlePlayUserDetail(user: GooglePlayUserModel, account: AccountModel)
    case appDetail(app: AppModel, account: AccountModel)
    case versionList(appId: String, platform: AppPlatform, account: AccountModel)
    case versionDetail(version: AppStoreVersionModel, account: AccountModel)
    case screenshotPreview(versionId: String, localizationId: String?, platform: AppPlatform?, appStoreState: AppStoreState?, account: AccountModel)
    case screenshotResolution(device: ScreenshotDeviceType, sets: [ScreenshotSetModel], account: AccountModel, appStoreState: AppStoreState?)
    case screenshotGrid(screenshots: [ScreenshotModel], account: AccountModel, appStoreState: AppStoreState?)
    case screenshotPage(screenshots: [ScreenshotModel], startIndex: Int, account: AccountModel, appStoreState: AppStoreState?)
    case appReviewInfo(versionId: String, account: AccountModel)
    case betaAppReviewInfo(appId: String, account: AccountModel)
    case appInformation(app: AppModel, account: AccountModel)
    case ageRating(ageRating: AgeRatingDeclarationModel, account: AccountModel)
    case manageLocalizations(appInfoId: String, primaryLocale: String, account: AccountModel)
    case appCategoryPicker(appInfoId: String, primaryCategoryId: String?, primarySubcategoryId: String?, secondaryCategoryId: String?, secondarySubcategoryId: String?, account: AccountModel)
    case archivedApps(account: AccountModel)
    case submissions(appId: String, appName: String?, account: AccountModel)
    case reviewSubmissionDetail(submission: ReviewSubmissionModel, account: AccountModel)
    case appHistory(appId: String, account: AccountModel)
    case appPrivacy(appId: String, account: AccountModel)
    case appAccessibility(appId: String, account: AccountModel)
    case ratingsReviews(appId: String, bundleId: String, appName: String, account: AccountModel)
    /// `appId` (the package name for Google Play) lets the detail keep the
    /// store's offline reviews cache in step after a reply; `nil` from screens
    /// that aren't an app's review list.
    /// `crashSpikeVersion`: Today linked the review to that version's crash
    /// spike (a banner says so).
    case reviewDetail(review: CustomerReviewModel, appName: String, account: AccountModel, appId: String? = nil,
                      crashSpikeVersion: String? = nil)
    case allReviews
    case testFlight(appId: String, account: AccountModel)
    case betaGroupDetail(group: BetaGroupModel, appId: String, account: AccountModel)
    case betaGroupTesters(group: BetaGroupModel, appId: String, account: AccountModel)
    case platformBuildsList(appId: String, platform: String, account: AccountModel)
    case allBuilds(appId: String, account: AccountModel)
    case testFlightFeedback(kind: BetaFeedbackKind, appId: String, account: AccountModel)
    case testFlightFeedbackDetail(feedback: BetaFeedbackModel, appId: String, account: AccountModel)
    /// App Detail → Offer Codes: the app's subscriptions and their offers.
    case offerCodes(app: AppModel, account: AccountModel)
    /// One subscription offer: its custom codes and one-time-use batches.
    case offerCodeDetail(offer: OfferCodeModel, subscription: OfferCodeSubscriptionModel, appId: String, account: AccountModel)
    case buildDetail(build: BuildModel, appId: String, account: AccountModel)
    case userDetail(user: UserModel, account: AccountModel)
    case analyticsReports(appId: String, appName: String, account: AccountModel)
    case analyticsReportDetail(appId: String, appName: String, report: AnalyticsCatalogReport, account: AccountModel)
    case analyticsReportFiles(appId: String, appName: String, report: AnalyticsCatalogReport, account: AccountModel)
}

final class HomeCoordinator: MainCoordinatorProtocol, SystemSettingsOpening {
    @Published var path = NavigationPath()

    /// When set, every route is handed to this closure instead of being pushed
    /// on `path`. The regular-width split view uses it for its content column:
    /// a row tapped in the middle column opens in the detail column instead of
    /// pushing inside the narrow list (`RootSplitCoordinator`).
    var routeHandler: ((HomeRoute) -> Void)?

    /// The account wizard presented over the Home (full screen), if any: the
    /// no-accounts call to action (`FirstAccountPrompt.entry`), the same
    /// Type step as the accounts list's "+"
    /// (`AccountsListCoordinator.presentWizard(.chooseKind)`).
    @Published var addAccountEntry: AccountWizardEntry?

    /// Where `addAccountEntry` was opened from, sent as the wizard's
    /// `source`: the Home's call to action unless the caller says otherwise
    /// (Now's toolbar "+").
    private(set) var addAccountSource: AccountWizardSource = .home

    /// The StackConnect Push subscription flow presented by the push
    /// settings gate (full screen, from its first page), if any
    /// (`pushSubscriptionGate(_:)`).
    @Published var pushSubscriptionFlow: PushSubscriptionFlowRequest?

    /// The Widgets gallery of Now presented as a sheet, if any
    /// (`presentNowWidgets(source:)`).
    @Published var nowWidgetsRequest: NowWidgetsRequest?

    /// A Now card or widget row opened a screen of an account that is gone:
    /// the alert that says so (with the Accounts list as a way out).
    @Published var missingAccountNotice: TodayMissingAccountNotice?

    /// The push destination asked for while the flow shows: opened once the
    /// flow ends subscribed, dropped otherwise.
    private(set) var pendingPushDestination: HomeRoute?

    /// A gate check in flight: a second tap waits for it.
    private var isCheckingPushAccess = false

    /// `nil` builds the live gate on first use (`PushSubscriptionGate.live()`).
    private var pushGate: (any PushFeatureGating)?

    /// When set, `popToRoot()` calls this closure instead of emptying `path`.
    /// The split view uses it to go back to its dashboard after an account is
    /// deleted, since there is no single stack to unwind there.
    var popToRootHandler: (() -> Void)?

    /// Leaves the app for its page in iOS Settings (Settings › Open iOS Settings).
    private let systemSettings: SystemSettingsOpening

    init(
        routeHandler: ((HomeRoute) -> Void)? = nil,
        popToRootHandler: (() -> Void)? = nil,
        systemSettings: SystemSettingsOpening = SystemSettingsOpener(),
        pushGate: (any PushFeatureGating)? = nil
    ) {
        self.routeHandler = routeHandler
        self.popToRootHandler = popToRootHandler
        self.systemSettings = systemSettings
        self.pushGate = pushGate
    }

    /// Single funnel for every `navigateTo…` call.
    func push(_ route: HomeRoute) {
        if let routeHandler {
            routeHandler(route)
        } else {
            path.append(route)
        }
    }

    /// Shadows `MainCoordinatorProtocol.popToRoot()` for callers holding a
    /// `HomeCoordinator` (every screen reads it from the environment).
    func popToRoot() {
        if let popToRootHandler {
            popToRootHandler()
        } else {
            path.removeLast(path.count)
        }
    }

    /// Opens the account wizard at `entry`: by default its Type step (choose
    /// the store first). `source` is the wizard's analytics source.
    func presentAddAccount(_ entry: AccountWizardEntry = .chooseKind, source: AccountWizardSource = .home) {
        addAccountSource = source
        addAccountEntry = entry
    }

    func dismissAddAccount() {
        addAccountEntry = nil
    }

    // MARK: Push settings gate

    /// The single way into a screen that configures push (Settings › Push and
    /// its provider screens, an account's Push Notifications, the Revenue
    /// gate's "Turn On Revenue Alerts"). With a StackConnect Push
    /// subscription (or before iOS 17.2, where the push pages are never
    /// offered) `route` opens; without one, only the subscription flow
    /// shows, from its first page, and `route` opens once it ends
    /// subscribed. Closed or declined: the user stays where they were.
    /// Returns the check's task (awaited by the unit tests).
    @MainActor
    @discardableResult
    func openPushDestination(_ route: HomeRoute) -> Task<Void, Never> {
        Task { await checkPushAccess(opening: route) }
    }

    /// `openPushDestination(_:)`'s work.
    @MainActor
    func checkPushAccess(opening route: HomeRoute) async {
        guard !isCheckingPushAccess, pushSubscriptionFlow == nil else { return }
        isCheckingPushAccess = true
        defer { isCheckingPushAccess = false }
        let gate = resolvedPushGate()
        guard gate.isGated, await !gate.hasSubscription() else {
            push(route)
            return
        }
        // A lapse whose one-time prompt wasn't answered: the settings screen
        // shows it (and its "subscription required" status), not the flow.
        if await gate.hasUnansweredLapse() {
            Log.print.info("[PushGate] No push subscription, unanswered lapse: opening the push settings for its prompt")
            push(route)
            return
        }
        Log.print.info("[PushGate] No push subscription: the subscription flow instead of the push settings")
        let context = await gate.flowContext(origin: .pushSettings)
        pendingPushDestination = route
        pushSubscriptionFlow = PushSubscriptionFlowRequest(context: context)
    }

    /// The "subscription ended" billing push (`DeepLink.pushSubscriptionSubscribe`):
    /// the subscription flow from its first page, over this stack as it is.
    /// `false` when there is nothing to buy (subscribed again, or before
    /// iOS 17.2, where the push pages are never offered): the caller opens
    /// Settings › Push instead. Nothing opens once the flow ends: the user
    /// stays where they were (the flow's last step sets up alerts).
    @MainActor
    func presentPushSubscriptionFlow() async -> Bool {
        // Already showing (a second tap on the push): leave it as it is.
        guard pushSubscriptionFlow == nil else { return true }
        let gate = resolvedPushGate()
        guard gate.isGated, await !gate.hasSubscription() else {
            Log.print.info("[PushGate] Billing push to subscribe, already subscribed: no flow")
            return false
        }
        Log.print.info("[PushGate] Billing push to subscribe: the subscription flow")
        let context = await gate.flowContext(origin: .pushSettings)
        pendingPushDestination = nil
        pushSubscriptionFlow = PushSubscriptionFlowRequest(context: context)
        return true
    }

    /// The flow ended (Close, Not now or finished): it goes away, and the
    /// destination asked for opens only when subscribed.
    @MainActor
    func pushSubscriptionFlowDidFinish(_ result: PushOnboardingResult) {
        let destination = pendingPushDestination
        pendingPushDestination = nil
        pushSubscriptionFlow = nil
        Log.print.info("[PushGate] Subscription flow ended: \(result.rawValue, privacy: .public)")
        if result == .subscribed, let destination {
            push(destination)
        }
    }

    @MainActor
    private func resolvedPushGate() -> any PushFeatureGating {
        if let pushGate { return pushGate }
        let gate = PushSubscriptionGate.live()
        pushGate = gate
        return gate
    }

    func navigateToAllAppsAndAccounts() {
        push(HomeRoute.allAppsAndAccounts)
    }

    func navigateToLicense() {
        push(HomeRoute.license)
    }

    func navigateToTipJar() {
        push(HomeRoute.tipJar)
    }

    /// Settings › Backup › Export backup.
    func navigateToBackupExport() {
        push(HomeRoute.backup(.export))
    }

    /// Settings › Backup › Import backup: the import flow, a sheet over the
    /// app (shared with incoming files and the onboarding).
    @MainActor
    func navigateToBackupImport(presenter: BackupImportPresenter? = nil) {
        (presenter ?? .shared).present(source: .settings)
    }

    /// The Audit, opening on `initialFilter` (the analytics opt-out sheet's
    /// "Open Audit" opens it on `.telemetry`).
    func navigateToNetworkAudit(initialFilter: NetworkAuditFilter = .all) {
        push(HomeRoute.networkAudit(initialFilter: initialFilter))
    }

    @MainActor
    @discardableResult
    func navigateToPushSettings() -> Task<Void, Never> {
        openPushDestination(HomeRoute.pushSettings)
    }

    /// StackConnect's page in the iOS Settings app (language, notifications,
    /// permissions). Not a route: it leaves the app.
    @MainActor
    func openSystemSettings() {
        systemSettings.openSystemSettings()
    }

    /// StackConnect's notification settings in the iOS Settings app.
    @MainActor
    func openNotificationSettings() {
        systemSettings.openNotificationSettings()
    }

    @MainActor
    @discardableResult
    func navigateToPushSettingsGitHub() -> Task<Void, Never> {
        openPushDestination(HomeRoute.pushSettingsGitHub)
    }

    @MainActor
    @discardableResult
    func navigateToPushSettingsGitLab() -> Task<Void, Never> {
        openPushDestination(HomeRoute.pushSettingsGitLab)
    }

    @MainActor
    @discardableResult
    func navigateToPushSettingsAzureDevOps() -> Task<Void, Never> {
        openPushDestination(HomeRoute.pushSettingsAzureDevOps)
    }

    @MainActor
    @discardableResult
    func navigateToPushSettingsAppStoreConnect() -> Task<Void, Never> {
        openPushDestination(HomeRoute.pushSettingsAppStoreConnect)
    }

    @MainActor
    @discardableResult
    func navigateToPushSettingsGooglePlay() -> Task<Void, Never> {
        openPushDestination(HomeRoute.pushSettingsGooglePlay)
    }

    /// The push settings of `account`'s provider, showing only that account.
    /// Nothing for a provider without push settings (Firebase).
    @MainActor
    @discardableResult
    func navigateToPushSettings(for account: AccountModel) -> Task<Void, Never>? {
        guard let destination = AccountPushSettingsDestination(provider: account.providerType) else { return nil }
        return openPushDestination(HomeRoute.accountPushSettings(destination, accountId: account.id))
    }

    /// The push settings of some items only (a repository, an app), through
    /// the push settings gate.
    @MainActor
    @discardableResult
    func navigateToScopedPushSettings(_ destination: ScopedPushSettingsDestination) -> Task<Void, Never> {
        openPushDestination(HomeRoute.scopedPushSettings(destination))
    }

    func navigateToNetworkAudit(_ route: NetworkAuditRoute) {
        switch route {
        case .event(let summary):
            push(HomeRoute.networkAuditEvent(summary))
        case .retention:
            push(HomeRoute.networkAuditRetention)
        }
    }

    func navigateToAccountSettings(_ account: AccountModel) {
        push(HomeRoute.accountSettings(account))
    }

    func navigateToAccountCredentials(_ account: AccountModel) {
        push(HomeRoute.accountCredentials(account))
    }

    func navigateToCertificatesList(_ account: AccountModel) {
        push(HomeRoute.certificatesList(account))
    }

    func navigateToCertificateDetail(certificate: CertificateModel, account: AccountModel) {
        push(HomeRoute.certificateDetail(certificate: certificate, account: account))
    }

    func navigateToCreateCertificate(_ account: AccountModel) {
        push(HomeRoute.createCertificate(account))
    }

    func navigateToProfilesList(_ account: AccountModel) {
        push(HomeRoute.profilesList(account))
    }

    func navigateToCreateProfile(_ account: AccountModel) {
        push(HomeRoute.createProfile(account))
    }

    func navigateToProfileDetail(profile: ProvisioningProfileModel, account: AccountModel) {
        push(HomeRoute.profileDetail(profile: profile, account: account))
    }

    func navigateToIdentifiersList(_ account: AccountModel) {
        push(HomeRoute.identifiersList(account))
    }

    func navigateToIdentifierDetail(bundleId: BundleIdentifierModel, account: AccountModel) {
        push(HomeRoute.identifierDetail(bundleId: bundleId, account: account))
    }

    func navigateToDevicesList(_ account: AccountModel) {
        push(HomeRoute.devicesList(account))
    }

    func navigateToDeviceDetail(device: DeviceModel, account: AccountModel) {
        push(HomeRoute.deviceDetail(device: device, account: account))
    }

    func navigateToImportDevices(_ account: AccountModel) {
        push(HomeRoute.importDevices(account))
    }

    func navigateToAccountsList() {
        push(HomeRoute.accountsList)
    }

    /// Home's Projects card.
    func navigateToProjectsList() {
        push(HomeRoute.projectsList)
    }

    func navigateToProject(id: UUID) {
        push(HomeRoute.stackProject(id: id))
    }

    /// The account's settings: the gear of every account content screen.
    func navigateToAccountDetail(_ account: AccountModel) {
        push(HomeRoute.accountDetail(account))
    }

    func navigateToAppList(_ account: AccountModel) {
        push(HomeRoute.appList(account))
    }

    func navigateToCodeRepositoryList(_ account: AccountModel) {
        push(HomeRoute.codeRepositoryList(account))
    }

    func navigateToCodeRepositoryDetail(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeRepositoryDetail(repository: repository, account: account))
    }

    func navigateToArchivedCodeRepositories(_ account: AccountModel) {
        push(HomeRoute.archivedCodeRepositories(account))
    }

    func navigateToNotImportedCodeRepositories(_ account: AccountModel) {
        push(HomeRoute.notImportedCodeRepositories(account))
    }

    func navigateToFirebaseProjectList(_ account: AccountModel) {
        push(HomeRoute.firebaseProjectList(account))
    }

    func navigateToFirebaseProjectDetail(project: FirebaseProjectModel, account: AccountModel) {
        push(HomeRoute.firebaseProjectDetail(project: project, account: account))
    }

    func navigateToFirebaseAppList(project: FirebaseProjectModel, account: AccountModel) {
        push(HomeRoute.firebaseAppList(project: project, account: account))
    }

    func navigateToRemoteConfig(project: FirebaseProjectModel, account: AccountModel) {
        push(HomeRoute.remoteConfig(project: project, account: account))
    }

    func navigateToAnalyticsDashboard(project: FirebaseProjectModel, account: AccountModel) {
        push(HomeRoute.analyticsDashboard(project: project, account: account))
    }

    /// A Firebase Analytics Home widget: its project's Analytics dashboard,
    /// once the account is read from storage (nothing when it's gone).
    @MainActor
    func openAnalyticsDashboard(_ target: HomeWidgetFirebaseTarget, storage: PersistentStorable? = SwiftDataStorable.shared) {
        Task { @MainActor in
            guard var account = try? await storage?.fetch(AccountModel.self, id: target.accountId),
                  account.providerType == .firebase else {
                Log.print.notice("[Home] Firebase widget references unknown account \(target.accountId, privacy: .public)")
                return
            }
            account.fillMissingRules()
            let project = FirebaseProjectModel(id: target.projectId, displayName: target.displayName, projectId: target.projectId)
            navigateToAnalyticsDashboard(project: project, account: account)
        }
    }

    func navigateToMessaging(project: FirebaseProjectModel, account: AccountModel) {
        push(HomeRoute.messaging(project: project, account: account))
    }

    func navigateToGrowthProjectDetail(project: GrowthProject, account: AccountModel) {
        push(HomeRoute.growthProjectDetail(project: project, account: account))
    }

    /// The Growth project detail's menu: each section opens its own screen.
    /// Apps and Messaging stay the Firebase modules (Firebase-only screens).
    func navigateToGrowthSection(_ section: GrowthMenuSection, project: GrowthProject, account: AccountModel) {
        switch section {
        case .apps:
            guard let firebase = FirebaseProjectModel(growth: project) else { return }
            push(HomeRoute.firebaseAppList(project: firebase, account: account))
        case .flags:
            push(HomeRoute.growthFlags(project: project, account: account))
        case .audiences:
            push(HomeRoute.growthAudiences(project: project, account: account))
        case .metrics:
            push(HomeRoute.growthMetrics(project: project, account: account))
        case .messaging:
            guard let firebase = FirebaseProjectModel(growth: project) else { return }
            push(HomeRoute.messaging(project: firebase, account: account))
        }
    }

    func navigateToGooglePlayAppList(_ account: AccountModel) {
        push(HomeRoute.googlePlayAppList(account))
    }

    func navigateToGooglePlayAppDetail(_ app: GooglePlayAppItem, account: AccountModel) {
        push(HomeRoute.googlePlayAppDetail(app: app, account: account))
    }

    func navigateToGooglePlayStoreListings(_ app: GooglePlayAppItem, account: AccountModel) {
        push(HomeRoute.googlePlayStoreListings(app: app, account: account))
    }

    func navigateToGooglePlayStoreListingDetail(_ listing: GooglePlayStoreListingModel, isDefaultLanguage: Bool) {
        push(HomeRoute.googlePlayStoreListingDetail(listing: listing, isDefaultLanguage: isDefaultLanguage))
    }

    func navigateToGooglePlayTracks(_ app: GooglePlayAppItem, account: AccountModel) {
        push(HomeRoute.googlePlayTracks(app: app, account: account))
    }

    func navigateToGooglePlayReleaseDetail(_ release: GooglePlayReleaseModel, track: String, app: GooglePlayAppItem, account: AccountModel) {
        push(HomeRoute.googlePlayReleaseDetail(app: app, account: account, track: track, release: release))
    }

    func navigateToGooglePlayAppInfo(_ app: GooglePlayAppItem, account: AccountModel) {
        push(HomeRoute.googlePlayAppInfo(app: app, account: account))
    }

    func navigateToGooglePlayUserDetail(_ user: GooglePlayUserModel, account: AccountModel) {
        push(HomeRoute.googlePlayUserDetail(user: user, account: account))
    }

    func navigateToAppDetail(_ app: AppModel, account: AccountModel) {
        push(HomeRoute.appDetail(app: app, account: account))
    }

    /// Opens a dashboard row's app in its own store's detail (plan H7).
    func navigate(to target: DashboardTarget, account: AccountModel) {
        switch target {
        case .appStore(let app):
            navigateToAppDetail(app, account: account)
        case .googlePlay(let app):
            navigateToGooglePlayAppDetail(app, account: account)
        }
    }

    /// Opens a dashboard row; when the widget couldn't read the accounts, the
    /// row's account is resolved from storage first (a row whose account is
    /// gone does nothing, logged).
    @MainActor
    func open(_ target: DashboardTarget, accountId: String, account: AccountModel?, storage: PersistentStorable? = SwiftDataStorable.shared) {
        if let account {
            navigate(to: target, account: account)
            return
        }
        Task { @MainActor in
            guard var resolved = try? await storage?.fetch(AccountModel.self, id: accountId) else {
                Log.print.notice("[Home] Dashboard row references unknown account \(accountId, privacy: .public)")
                return
            }
            resolved.fillMissingRules()
            navigate(to: target, account: resolved)
        }
    }

    /// Opens a dashboard review in Review Detail (Play reviews carry their
    /// package so the detail keeps the Play reviews cache in step).
    @MainActor
    func open(_ item: DashboardReview, crashSpikeVersion: String? = nil, storage: PersistentStorable? = SwiftDataStorable.shared) {
        let appId = item.provider == .googlePlay ? item.appId : nil
        if let account = item.account {
            navigateToReviewDetail(review: item.review, appName: item.appName, account: account, appId: appId,
                                   crashSpikeVersion: crashSpikeVersion)
            return
        }
        Task { @MainActor in
            guard var resolved = try? await storage?.fetch(AccountModel.self, id: item.accountId) else {
                Log.print.notice("[Home] Dashboard review references unknown account \(item.accountId, privacy: .public)")
                return
            }
            resolved.fillMissingRules()
            navigateToReviewDetail(review: item.review, appName: item.appName, account: resolved, appId: appId,
                                   crashSpikeVersion: crashSpikeVersion)
        }
    }

    func navigateToVersionList(appId: String, platform: AppPlatform, account: AccountModel) {
        push(HomeRoute.versionList(appId: appId, platform: platform, account: account))
    }

    func navigateToVersionDetail(_ version: AppStoreVersionModel, account: AccountModel) {
        push(HomeRoute.versionDetail(version: version, account: account))
    }

    func navigateToScreenshotPreview(versionId: String, account: AccountModel, localizationId: String? = nil, platform: AppPlatform? = nil, appStoreState: AppStoreState? = nil) {
        push(HomeRoute.screenshotPreview(versionId: versionId, localizationId: localizationId, platform: platform, appStoreState: appStoreState, account: account))
    }

    func navigateToScreenshotResolution(device: ScreenshotDeviceType, sets: [ScreenshotSetModel], account: AccountModel, appStoreState: AppStoreState?) {
        push(HomeRoute.screenshotResolution(device: device, sets: sets, account: account, appStoreState: appStoreState))
    }

    func navigateToScreenshotGrid(screenshots: [ScreenshotModel], account: AccountModel, appStoreState: AppStoreState?) {
        push(HomeRoute.screenshotGrid(screenshots: screenshots, account: account, appStoreState: appStoreState))
    }

    func navigateToScreenshotPage(screenshots: [ScreenshotModel], startIndex: Int = 0, account: AccountModel, appStoreState: AppStoreState?) {
        push(HomeRoute.screenshotPage(screenshots: screenshots, startIndex: startIndex, account: account, appStoreState: appStoreState))
    }

    func navigateToAppReviewInfo(versionId: String, account: AccountModel) {
        push(HomeRoute.appReviewInfo(versionId: versionId, account: account))
    }

    func navigateToBetaAppReviewInfo(appId: String, account: AccountModel) {
        push(HomeRoute.betaAppReviewInfo(appId: appId, account: account))
    }

    func navigateToAppInformation(app: AppModel, account: AccountModel) {
        push(HomeRoute.appInformation(app: app, account: account))
    }

    func navigateToAgeRating(ageRating: AgeRatingDeclarationModel, account: AccountModel) {
        push(HomeRoute.ageRating(ageRating: ageRating, account: account))
    }

    func navigateToManageLocalizations(appInfoId: String, primaryLocale: String, account: AccountModel) {
        push(HomeRoute.manageLocalizations(appInfoId: appInfoId, primaryLocale: primaryLocale, account: account))
    }

    func navigateToArchivedApps(account: AccountModel) {
        push(HomeRoute.archivedApps(account: account))
    }

    func navigateToAppHistory(appId: String, account: AccountModel) {
        push(HomeRoute.appHistory(appId: appId, account: account))
    }

    func navigateToAppPrivacy(appId: String, account: AccountModel) {
        push(HomeRoute.appPrivacy(appId: appId, account: account))
    }

    func navigateToAppAccessibility(appId: String, account: AccountModel) {
        push(HomeRoute.appAccessibility(appId: appId, account: account))
    }

    func navigateToRatingsReviews(appId: String, bundleId: String, appName: String, account: AccountModel) {
        push(HomeRoute.ratingsReviews(appId: appId, bundleId: bundleId, appName: appName, account: account))
    }

    func navigateToReviewDetail(review: CustomerReviewModel, appName: String, account: AccountModel, appId: String? = nil,
                                crashSpikeVersion: String? = nil) {
        push(HomeRoute.reviewDetail(review: review, appName: appName, account: account, appId: appId,
                                    crashSpikeVersion: crashSpikeVersion))
    }

    func navigateToAllReviews() {
        push(HomeRoute.allReviews)
    }

    func navigateToTestFlight(appId: String, account: AccountModel) {
        push(HomeRoute.testFlight(appId: appId, account: account))
    }

    func navigateToBetaGroupDetail(group: BetaGroupModel, appId: String, account: AccountModel) {
        push(HomeRoute.betaGroupDetail(group: group, appId: appId, account: account))
    }

    func navigateToBetaGroupTesters(group: BetaGroupModel, appId: String, account: AccountModel) {
        push(HomeRoute.betaGroupTesters(group: group, appId: appId, account: account))
    }

    func navigateToPlatformBuildsList(appId: String, platform: String, account: AccountModel) {
        push(HomeRoute.platformBuildsList(appId: appId, platform: platform, account: account))
    }

    /// TestFlight's "All Builds": every build of the app, grouped by version.
    func navigateToAllBuilds(appId: String, account: AccountModel) {
        push(HomeRoute.allBuilds(appId: appId, account: account))
    }

    /// TestFlight's "Crash Feedback" / "Screenshot Feedback": the testers' feedback of `kind`.
    func navigateToTestFlightFeedback(kind: BetaFeedbackKind, appId: String, account: AccountModel) {
        push(HomeRoute.testFlightFeedback(kind: kind, appId: appId, account: account))
    }

    func navigateToTestFlightFeedbackDetail(feedback: BetaFeedbackModel, appId: String, account: AccountModel) {
        push(HomeRoute.testFlightFeedbackDetail(feedback: feedback, appId: appId, account: account))
    }

    /// App Detail's "Offer Codes": the subscriptions of the app and their offers.
    func navigateToOfferCodes(app: AppModel, account: AccountModel) {
        push(HomeRoute.offerCodes(app: app, account: account))
    }

    func navigateToOfferCodeDetail(
        offer: OfferCodeModel,
        subscription: OfferCodeSubscriptionModel,
        appId: String,
        account: AccountModel
    ) {
        push(HomeRoute.offerCodeDetail(offer: offer, subscription: subscription, appId: appId, account: account))
    }

    func navigateToBuildDetail(build: BuildModel, appId: String, account: AccountModel) {
        push(HomeRoute.buildDetail(build: build, appId: appId, account: account))
    }

    func navigateToUserDetail(user: UserModel, account: AccountModel) {
        push(HomeRoute.userDetail(user: user, account: account))
    }

    func navigateToSubmissions(appId: String, appName: String?, account: AccountModel) {
        push(HomeRoute.submissions(appId: appId, appName: appName, account: account))
    }

    func navigateToReviewSubmissionDetail(submission: ReviewSubmissionModel, account: AccountModel) {
        push(HomeRoute.reviewSubmissionDetail(submission: submission, account: account))
    }

    /// The three Analytics Reports routes are refused for accounts added
    /// with Sign in with Apple ID (`AccountFeature.analyticsReports`):
    /// the web session can't reach them, whatever screen asks.
    func navigateToAnalyticsReports(appId: String, appName: String, account: AccountModel) {
        guard account.supports(.analyticsReports) else { return }
        push(HomeRoute.analyticsReports(appId: appId, appName: appName, account: account))
    }

    func navigateToAnalyticsReportDetail(appId: String, appName: String, report: AnalyticsCatalogReport, account: AccountModel) {
        guard account.supports(.analyticsReports) else { return }
        push(HomeRoute.analyticsReportDetail(appId: appId, appName: appName, report: report, account: account))
    }

    func navigateToAnalyticsReportFiles(appId: String, appName: String, report: AnalyticsCatalogReport, account: AccountModel) {
        guard account.supports(.analyticsReports) else { return }
        push(HomeRoute.analyticsReportFiles(appId: appId, appName: appName, report: report, account: account))
    }

    func navigateToAppCategoryPicker(
        appInfoId: String,
        primaryCategoryId: String?,
        primarySubcategoryId: String?,
        secondaryCategoryId: String?,
        secondarySubcategoryId: String?,
        account: AccountModel
    ) {
        push(HomeRoute.appCategoryPicker(
            appInfoId: appInfoId,
            primaryCategoryId: primaryCategoryId,
            primarySubcategoryId: primarySubcategoryId,
            secondaryCategoryId: secondaryCategoryId,
            secondarySubcategoryId: secondarySubcategoryId,
            account: account
        ))
    }
}
