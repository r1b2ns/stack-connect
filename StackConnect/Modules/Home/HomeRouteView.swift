import SwiftUI

// MARK: - Route View

/// The screen of a `HomeRoute`. Single source of truth for the route → factory
/// mapping, used by the compact Home stack, by the split view's detail column
/// stack and as the split view's detail root (`RootSplitView`).
struct HomeRouteView: View {

    let route: HomeRoute

    var body: some View {
        switch route {
        case .allAppsAndAccounts:
            AllAppsAndAccountsViewFactory.build()
        case .accountDetail(let account):
            SettingsAccountDetailViewFactory.build(account: account)
        case .license:
            LicenseViewFactory.build()
        case .tipJar:
            TipJarViewFactory.build()
        case .backup(let route):
            BackupViewFactory.build(route: route)
        case .networkAudit(let initialFilter):
            NetworkAuditViewFactory.build(initialFilter: initialFilter)
        case .networkAuditEvent(let summary):
            NetworkAuditDetailViewFactory.build(summary: summary)
        case .networkAuditRetention:
            NetworkAuditRetentionViewFactory.build()
        case .pushSettings:
            PushSettingsViewFactory.build()
        case .pushSettingsGitHub:
            PushSettingsHubDestinationView(destination: .codeHost(.github))
        case .pushSettingsGitLab:
            PushSettingsHubDestinationView(destination: .codeHost(.gitlab))
        case .pushSettingsAzureDevOps:
            PushSettingsHubDestinationView(destination: .codeHost(.azureDevOps))
        case .pushSettingsAppStoreConnect:
            PushSettingsHubDestinationView(destination: .appStoreConnect)
        case .pushSettingsGooglePlay:
            PushSettingsHubDestinationView(destination: .googlePlay)
        case .accountPushSettings(let destination, let accountId):
            // On the grouped gray in every state, like the hub's own
            // destinations (`PushSettingsHubDestinationView`).
            Group {
                switch destination {
                case .codeHost(let host):
                    GitHubPushSettingsViewFactory.build(host: host, accountScope: accountId)
                case .appStoreConnect:
                    AppStorePushSettingsViewFactory.build(accountScope: accountId)
                case .googlePlay:
                    GooglePlayPushSettingsViewFactory.build(accountScope: accountId)
                }
            }
            .stackGroupedBackground()
        case .scopedPushSettings(let destination):
            ScopedPushSettingsView(destination: destination)
        case .authenticatorAccount(let id):
            AuthenticatorDetailViewFactory.build(accountId: id)
        case .authenticatorSettings:
            AuthenticatorSettingsViewFactory.build()
        case .accountSettings(let account):
            AccountSettingsViewFactory.build(account: account)
        case .accountCredentials(let account):
            AccountCredentialsViewFactory.build(account: account)
        case .certificatesList(let account):
            CertificatesListViewFactory.build(account: account)
        case .createCertificate(let account):
            CreateCertificateViewFactory.build(account: account)
        case .certificateDetail(let certificate, let account):
            CertificateDetailViewFactory.build(account: account, certificate: certificate)
        case .profilesList(let account):
            ProfilesListViewFactory.build(account: account)
        case .createProfile(let account):
            CreateProfileViewFactory.build(account: account)
        case .profileDetail(let profile, let account):
            ProfileDetailViewFactory.build(account: account, profile: profile)
        case .identifiersList(let account):
            IdentifiersListViewFactory.build(account: account)
        case .identifierDetail(let bundleId, let account):
            IdentifierDetailViewFactory.build(account: account, bundleId: bundleId)
        case .devicesList(let account):
            DevicesListViewFactory.build(account: account)
        case .deviceDetail(let device, let account):
            DeviceDetailViewFactory.build(account: account, device: device)
        case .importDevices(let account):
            ImportDevicesViewFactory.build(account: account)
        case .accountsList:
            AccountsListViewFactory.build()
        case .projectsList:
            ProjectsListViewFactory.build()
        case .stackProject(let id):
            StackProjectViewFactory.build(projectId: id)
        case .appList(let account):
            StoresScreens.buildAppList(account: account)
        case .firebaseProjectList(let account):
            GrowthScreens.buildProjectList(account: account)
        case .firebaseProjectDetail(let project, let account):
            FirebaseProjectDetailViewFactory.build(project: project, account: account)
        case .firebaseAppList(let project, let account):
            FirebaseAppListViewFactory.build(account: account, project: project)
        case .remoteConfig(let project, let account):
            GrowthScreens.buildRemoteConfig(project: project, account: account)
        case .analyticsDashboard(let project, let account):
            AnalyticsDashboardViewFactory.build(project: project, account: account)
        case .messaging(let project, let account):
            MessagingViewFactory.build(project: project, account: account)
        case .growthProjectDetail(let project, let account):
            GrowthProjectDetailViewFactory.build(project: project, account: account)
        case .growthFlags(let project, let account):
            GrowthFlagsViewFactory.build(project: project, account: account)
        case .growthAudiences(let project, let account):
            GrowthAudiencesViewFactory.build(project: project, account: account)
        case .growthMetrics(let project, let account):
            GrowthMetricsViewFactory.build(project: project, account: account)
        case .googlePlayAppList(let account):
            StoresScreens.buildAppList(account: account)
        case .codeRepositoryList(let account):
            CodeRepositoryListViewFactory.build(account: account)
        case .codeRepositoryDetail(let repository, let account):
            CodeRepositoryDetailViewFactory.build(repository: repository, account: account)
        case .codeBranches(let repository, let account, let selection):
            CodeBranchesViewFactory.build(repository: repository, account: account, selection: selection)
        case .codeTags(let repository, let account, let selection):
            CodeTagsViewFactory.build(repository: repository, account: account, selection: selection)
        case .codeReleases(let repository, let account):
            CodeReleasesViewFactory.build(repository: repository, account: account)
        case .codeReleaseDetail(let release, let repository, let account):
            CodeReleaseDetailViewFactory.build(release: release, repository: repository, account: account)
        case .codeContributors(let repository, let account):
            CodeContributorsViewFactory.build(repository: repository, account: account)
        case .codeRepositorySettings(let repository, let account):
            CodeRepositorySettingsViewFactory.build(repository: repository, account: account)
        case .codeFiles(let repository, let account, let ref, let path):
            CodeFilesViewFactory.build(repository: repository, account: account, ref: ref, path: path)
        case .codeFile(let repository, let account, let ref, let path):
            CodeFileViewFactory.build(repository: repository, account: account, ref: ref, path: path)
        case .codeIssues(let repository, let account):
            CodeIssuesViewFactory.build(repository: repository, account: account)
        case .codeIssueDetail(let number, let issue, let repository, let account):
            CodeIssueDetailViewFactory.build(number: number, issue: issue, repository: repository, account: account)
        case .codeReadme(let readme, let repository, let account, let ref):
            CodeReadmeViewFactory.build(readme: readme, repository: repository, account: account, ref: ref)
        case .codeCommits(let repository, let account, let ref):
            CodeCommitsViewFactory.build(repository: repository, account: account, ref: ref)
        case .codePullRequests(let repository, let account):
            CodePullRequestListViewFactory.build(repository: repository, account: account)
        case .codePullRequestDetail(let pull, let repository, let account, let focus):
            CodePullRequestDetailViewFactory.build(pull: pull, repository: repository, account: account, focus: focus)
        case .codePullRequestFiles(let loaded):
            CodePullRequestFilesViewFactory.build(review: loaded.review)
        case .codePullRequestFileDiff(let loaded, let path):
            CodePullRequestFileDiffViewFactory.build(review: loaded.review, path: path)
        case .codeCommitDetail(let commit, let repository, let account, let branch):
            CodeCommitDetailViewFactory.build(commit: commit, repository: repository, account: account, branch: branch)
        case .codeFileDiff(let commit, let path, let repository, let account):
            CodeFileDiffViewFactory.build(commit: commit.detail, path: path, repository: repository, account: account)
        case .codeRuns(let repository, let account, let scope, let filter):
            CodeRunsViewFactory.build(repository: repository, account: account, scope: scope, filter: filter)
        case .archivedCodeRepositories(let account):
            ArchivedCodeRepositoriesViewFactory.build(account: account)
        case .notImportedCodeRepositories(let account):
            NotImportedCodeRepositoriesViewFactory.build(account: account)
        case .pipelineRunDetail(let run, let repository, let account, let jobId):
            PipelineRunDetailViewFactory.build(run: run, repository: repository, account: account, jobId: jobId)
        case .codeFeed(let account):
            CodeFeedViewFactory.build(account: account)
        case .codePush(let reference, let repository, let account):
            CodePushViewFactory.build(reference: reference, repository: repository, account: account)
        case .deliveryTracker(let delivery, let account):
            DeliveryTrackerViewFactory.build(delivery: delivery, account: account)
        case .revenue(let target):
            RevenueViewFactory.build(target: target)
        case .todayActivity(let newSince):
            TodayActivityViewFactory.build(newSince: newSince)
        case .nowWidgetList(let kind, let newSince):
            NowWidgetListViewFactory.build(kind: kind, newSince: newSince)
        case .nowPipelineRuns:
            NowWidgetListViewFactory.buildPipelineRuns()
        case .storeAppDetail(let app, let account):
            StoreAppDetailViewFactory.build(app: app, account: account)
        case .storeReleases(let app, let account):
            StoreReleasesViewFactory.build(app: app, account: account)
        case .storeReleaseDetail(let release, let app, let account):
            StoreReleaseDetailViewFactory.build(release: release, app: app, account: account)
        case .storeBuilds(let app, let account):
            StoreBuildsViewFactory.build(app: app, account: account)
        case .storeTesterGroups(let app, let account):
            StoreTesterGroupsViewFactory.build(app: app, account: account)
        case .storeListings(let app, let account):
            StoreListingsViewFactory.build(app: app, account: account)
        case .storeListingDetail(let listing, let app, let account):
            StoreListingDetailViewFactory.build(listing: listing, app: app, account: account)
        case .teamMembers(let account, let app):
            TeamMembersViewFactory.build(account: account, app: app)
        case .teamMemberDetail(let member, let account):
            TeamMemberDetailViewFactory.build(member: member, account: account)
        case .storeUsers(let account):
            StoreUsersViewFactory.build(account: account)
        case .googlePlayAppDetail(let app, let account):
            GooglePlayAppDetailViewFactory.build(app: app, account: account)
        case .googlePlayStoreListings(let app, let account):
            GooglePlayStoreListingsViewFactory.build(app: app, account: account)
        case .googlePlayStoreListingDetail(let listing, let isDefaultLanguage):
            GooglePlayStoreListingDetailViewFactory.build(listing: listing, isDefaultLanguage: isDefaultLanguage)
        case .googlePlayTracks(let app, let account):
            GooglePlayTracksViewFactory.build(app: app, account: account)
        case .googlePlayReleaseDetail(let app, let account, let track, let release):
            GooglePlayReleaseDetailViewFactory.build(app: app, account: account, track: track, release: release)
        case .googlePlayAppInfo(let app, let account):
            GooglePlayAppInfoViewFactory.build(app: app, account: account)
        case .googlePlayUserDetail(let user, let account):
            GooglePlayUserDetailViewFactory.build(user: user, account: account)
        case .appDetail(let app, let account):
            AppDetailViewFactory.build(app: app, account: account)
        case .versionList(let appId, let platform, let account):
            VersionListViewFactory.build(appId: appId, platform: platform, account: account)
        case .versionDetail(let version, let account):
            VersionDetailViewFactory.build(version: version, account: account)
        case .screenshotPreview(let versionId, let localizationId, let platform, let appStoreState, let account):
            ScreenshotPreviewViewFactory.build(versionId: versionId, account: account, localizationId: localizationId, platform: platform, appStoreState: appStoreState)
        case .screenshotResolution(let device, let sets, let account, let appStoreState):
            ScreenshotResolutionViewFactory.build(device: device, sets: sets, account: account, appStoreState: appStoreState)
        case .screenshotGrid(let screenshots, let account, let appStoreState):
            ScreenshotGridViewFactory.build(screenshots: screenshots, account: account, appStoreState: appStoreState)
        case .screenshotPage(let screenshots, let startIndex, let account, let appStoreState):
            ScreenshotPageViewFactory.build(screenshots: screenshots, startIndex: startIndex, account: account, appStoreState: appStoreState)
        case .appReviewInfo(let versionId, let account):
            AppReviewInfoViewFactory.build(versionId: versionId, account: account)
        case .betaAppReviewInfo(let appId, let account):
            BetaAppReviewInfoViewFactory.build(appId: appId, account: account)
        case .appInformation(let app, let account):
            AppInformationViewFactory.build(app: app, account: account)
        case .ageRating(let ageRating, let account):
            AgeRatingViewFactory.build(ageRating: ageRating, account: account)
        case .manageLocalizations(let appInfoId, let primaryLocale, let account):
            ManageLocalizationsViewFactory.build(appInfoId: appInfoId, primaryLocale: primaryLocale, account: account)
        case .appCategoryPicker(let appInfoId, let primaryCategoryId, let primarySubcategoryId, let secondaryCategoryId, let secondarySubcategoryId, let account):
            AppCategoryPickerViewFactory.build(appInfoId: appInfoId, currentCategoryId: primaryCategoryId, currentSubcategoryId: primarySubcategoryId, currentSecondaryCategoryId: secondaryCategoryId, currentSecondarySubcategoryId: secondarySubcategoryId, account: account)
        case .archivedApps(let account):
            ArchivedAppsViewFactory.build(account: account)
        case .appHistory(let appId, let account):
            AppHistoryViewFactory.build(appId: appId, account: account)
        case .appPrivacy(let appId, let account):
            AppPrivacyViewFactory.build(appId: appId, account: account)
        case .appAccessibility(let appId, let account):
            AppAccessibilityViewFactory.build(appId: appId, account: account)
        case .ratingsReviews(let appId, let bundleId, let appName, let account):
            RatingsReviewsViewFactory.build(appId: appId, bundleId: bundleId, appName: appName, account: account)
        case .reviewDetail(let review, let appName, let account, let appId, let crashSpikeVersion):
            ReviewDetailViewFactory.build(review: review, appName: appName, account: account, appId: appId,
                                          crashSpikeVersion: crashSpikeVersion)
        case .allReviews:
            AllReviewsViewFactory.build()
        case .testFlight(let appId, let account):
            TestFlightViewFactory.build(appId: appId, account: account)
        case .betaGroupDetail(let group, let appId, let account):
            BetaGroupDetailViewFactory.build(group: group, appId: appId, account: account)
        case .betaGroupTesters(let group, let appId, let account):
            BetaGroupTestersViewFactory.build(group: group, appId: appId, account: account)
        case .platformBuildsList(let appId, let platform, let account):
            PlatformBuildsViewFactory.build(appId: appId, platform: platform, account: account)
        case .allBuilds(let appId, let account):
            AllBuildsViewFactory.build(appId: appId, account: account)
        case .testFlightFeedback(let kind, let appId, let account):
            TestFlightFeedbackViewFactory.build(kind: kind, appId: appId, account: account)
        case .testFlightFeedbackDetail(let feedback, let appId, let account):
            TestFlightFeedbackDetailViewFactory.build(feedback: feedback, appId: appId, account: account)
        case .offerCodes(let app, let account):
            OfferCodesViewFactory.build(app: app, account: account)
        case .offerCodeDetail(let offer, let subscription, let appId, let account):
            OfferCodeDetailViewFactory.build(offer: offer, subscription: subscription, appId: appId, account: account)
        case .buildDetail(let build, let appId, let account):
            BuildDetailViewFactory.build(build: build, appId: appId, account: account)
        case .submissions(let appId, let appName, let account):
            SubmissionsViewFactory.build(appId: appId, appName: appName, account: account)
        case .reviewSubmissionDetail(let submission, let account):
            AppReviewDetailViewFactory.build(submission: submission, account: account)
        case .userDetail(let user, let account):
            UserDetailViewFactory.build(user: user, account: account)
        case .analyticsReports(let appId, let appName, let account):
            AnalyticsReportsViewFactory.build(appId: appId, appName: appName, account: account)
        case .analyticsReportDetail(let appId, let appName, let report, let account):
            AnalyticsReportDetailViewFactory.build(appId: appId, appName: appName, report: report, account: account)
        case .analyticsReportFiles(let appId, let appName, let report, let account):
            AnalyticsReportFilesViewFactory.build(appId: appId, appName: appName, report: report, account: account)
        }
    }
}

// MARK: - Navigation Destinations

extension View {
    /// Registers `HomeRouteView` for every `HomeRoute` pushed on the enclosing
    /// `NavigationStack`.
    ///
    /// - Parameter coordinator: injected into every destination when set. A
    ///   stack inside a `NavigationSplitView` column does not hand the
    ///   environment objects set on it down to its pushed screens, so the split
    ///   view passes its detail coordinator explicitly.
    @ViewBuilder
    func homeNavigationDestinations(coordinator: HomeCoordinator? = nil) -> some View {
        if let coordinator {
            stackNavigationDestination(for: HomeRoute.self) { route in
                HomeRouteView(route: route)
                    .environmentObject(coordinator)
            }
        } else {
            stackNavigationDestination(for: HomeRoute.self) { route in
                HomeRouteView(route: route)
            }
        }
    }
}
