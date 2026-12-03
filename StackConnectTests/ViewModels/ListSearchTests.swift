import XCTest
import StackProtocols
@testable import StackConnect

/// The local search of every list that got a search field: each filters the
/// data already loaded, on the fields its row shows (`StackSearch`).
@MainActor
final class ListSearchTests: XCTestCase {

    private let account = AccountModel(name: "Team", providerType: .apple)

    // MARK: - Select Testers (InternalTesterPickerSheet)

    func testTesterPickerMatchesNameEmailAndRole() {
        let members = [
            TeamMemberModel(id: "1", firstName: "Ana", lastName: "Souza", username: "ana@example.com", roles: ["ADMIN"]),
            TeamMemberModel(id: "2", firstName: "Bruno", lastName: "Lima", username: "bruno@corp.com", roles: ["DEVELOPER"]),
            TeamMemberModel(id: "3", firstName: "José", lastName: nil, username: "jose@example.com", roles: ["APP_MANAGER"])
        ]

        XCTAssertEqual(InternalTesterPickerSheet.filter(members, query: "souza").map(\.id), ["1"])
        XCTAssertEqual(InternalTesterPickerSheet.filter(members, query: "corp.com").map(\.id), ["2"])
        XCTAssertEqual(InternalTesterPickerSheet.filter(members, query: "app manager").map(\.id), ["3"])
        XCTAssertEqual(InternalTesterPickerSheet.filter(members, query: "JOSE").map(\.id), ["3"])
        XCTAssertEqual(InternalTesterPickerSheet.filter(members, query: "").count, 3)
        XCTAssertTrue(InternalTesterPickerSheet.filter(members, query: "zzz").isEmpty)
    }

    // MARK: - TestFlight

    func testTestFlightSearchNarrowsGroupsByNameAndBuildsByVersion() {
        var state = TestFlightUiState(appId: "app", account: account)
        state.groups = [
            makeGroup(id: "g1", name: "QA Team", isInternal: true),
            makeGroup(id: "g2", name: "Public Beta", isInternal: false)
        ]
        state.builds = [
            BuildModel(id: "b1", version: "100", marketingVersion: "2.0.0", platform: "IOS"),
            BuildModel(id: "b2", version: "200", marketingVersion: "2.1.0", platform: "IOS")
        ]

        state.searchQuery = "beta"
        XCTAssertTrue(state.isSearching)
        XCTAssertEqual(state.internalGroups.map(\.id), [])
        XCTAssertEqual(state.externalGroups.map(\.id), ["g2"])
        XCTAssertTrue(state.recentBuilds.isEmpty)
        XCTAssertEqual(state.searchResultCount, 1)

        state.searchQuery = "2.1.0"
        XCTAssertEqual(state.recentBuilds.map(\.id), ["b2"])
        XCTAssertEqual(state.buildsByPlatform.flatMap(\.builds).map(\.id), ["b2"])

        state.searchQuery = ""
        XCTAssertEqual(state.searchResultCount, 4)
    }

    // MARK: - Builds

    func testPlatformBuildsMatchMarketingVersionAndBuildNumber() {
        var state = PlatformBuildsUiState(appId: "app", platform: "IOS", account: account)
        state.builds = [
            BuildModel(id: "b1", version: "1232", marketingVersion: "3.0.0"),
            BuildModel(id: "b2", version: "1300", marketingVersion: "3.1.0")
        ]

        state.searchQuery = "1232"
        XCTAssertEqual(state.filteredBuilds.map(\.id), ["b1"])
        state.searchQuery = "3.1"
        XCTAssertEqual(state.filteredBuilds.map(\.id), ["b2"])
        state.searchQuery = " "
        XCTAssertFalse(state.isSearching)
        XCTAssertEqual(state.filteredBuilds.count, 2)
    }

    func testAvailableBuildsMatchVersion() {
        var state = AvailableBuildsForPlatformUiState(appId: "app", platform: "IOS", account: account, assignedBuildIds: [])
        state.builds = [
            BuildModel(id: "b1", version: "10", marketingVersion: "1.0"),
            BuildModel(id: "b2", version: "11", marketingVersion: "1.1")
        ]

        state.searchQuery = "1.1"
        XCTAssertEqual(state.filteredBuilds.map(\.id), ["b2"])
        state.searchQuery = "9.9"
        XCTAssertTrue(state.filteredBuilds.isEmpty)
    }

    func testBuildPickerMatchesVersion() {
        let builds = [
            BuildModel(id: "b1", version: "42", marketingVersion: "5.0.0"),
            BuildModel(id: "b2", version: "43", marketingVersion: "5.0.1")
        ]

        XCTAssertEqual(BuildPickerSheet.builds(builds, matchingSearch: "(43)").map(\.id), ["b2"])
        XCTAssertEqual(BuildPickerSheet.builds(builds, matchingSearch: "5.0").map(\.id), ["b1", "b2"])
        XCTAssertEqual(BuildPickerSheet.builds(builds, matchingSearch: "").count, 2)
    }

    // MARK: - Versions & history

    func testVersionListMatchesVersionString() {
        var state = VersionListUiState(appId: "app", platform: .ios, account: account)
        state.versions = [
            AppStoreVersionModel(id: "v1", versionString: "2.4.0", appId: "app"),
            AppStoreVersionModel(id: "v2", versionString: "2.5.0", appId: "app")
        ]

        state.searchQuery = "2.5"
        XCTAssertEqual(state.filteredVersions.map(\.id), ["v2"])
        state.searchQuery = ""
        XCTAssertEqual(state.filteredVersions.count, 2)
    }

    func testAppHistoryKeepsWholeGroupOnVersionMatchAndOnlyMatchingEntriesOtherwise() {
        var state = AppHistoryUiState(appId: "app", account: account)
        state.groups = [
            AppHistoryGroup(id: "g1", versionString: "1.0", platform: .ios, entries: [
                AppHistoryEntry(id: "e1", activity: "Submitted for review", actorName: "Ana", status: "Waiting", statusColor: .orange),
                AppHistoryEntry(id: "e2", activity: "Released", actorName: "Bruno", status: "Ready", statusColor: .green)
            ]),
            AppHistoryGroup(id: "g2", versionString: "2.0", platform: .ios, entries: [
                AppHistoryEntry(id: "e3", activity: "Rejected", actorName: "Apple", status: "Rejected", statusColor: .red)
            ])
        ]

        state.searchQuery = "2.0"
        XCTAssertEqual(state.filteredGroups.map(\.id), ["g2"])
        XCTAssertEqual(state.filteredEntryCount, 1)

        state.searchQuery = "bruno"
        XCTAssertEqual(state.filteredGroups.map(\.id), ["g1"])
        XCTAssertEqual(state.filteredGroups.first?.entries.map(\.id), ["e2"])

        state.searchQuery = "nothing"
        XCTAssertTrue(state.filteredGroups.isEmpty)
    }

    func testSubmissionsMatchVersionAndSubmitter() {
        var state = SubmissionsUiState(appId: "app", appName: "App", account: account)
        state.submissions = [
            ReviewSubmissionModel(id: "s1", appId: "app", platform: "IOS", submittedDate: nil, state: "COMPLETE",
                                  versionString: "1.2.0", versionId: nil, submittedByName: "Ana Souza", submittedByEmail: nil),
            ReviewSubmissionModel(id: "s2", appId: "app", platform: "IOS", submittedDate: nil, state: "READY_FOR_REVIEW",
                                  versionString: "1.3.0", versionId: nil, submittedByName: nil, submittedByEmail: nil)
        ]

        state.searchQuery = "1.3"
        XCTAssertEqual(state.filteredSubmissions.map(\.id), ["s2"])
        state.searchQuery = "souza"
        XCTAssertEqual(state.filteredSubmissions.map(\.id), ["s1"])
    }

    // MARK: - Reviews

    func testRatingsReviewsMatchTitleBodyAndAuthorOfLoadedReviews() {
        var state = RatingsReviewsUiState(appId: "app", bundleId: "b", account: account, traits: .appStore)
        state.reviews = [
            CustomerReviewModel(id: "r1", rating: 5, title: "Great app", body: "Love it", reviewerNickname: "happy"),
            CustomerReviewModel(id: "r2", rating: 1, title: "Crashes", body: "Crashes on launch", reviewerNickname: "Zoë")
        ]

        state.searchQuery = "launch"
        XCTAssertEqual(state.filteredReviews.map(\.id), ["r2"])
        state.searchQuery = "zoe"
        XCTAssertEqual(state.filteredReviews.map(\.id), ["r2"])
        state.searchQuery = "GREAT"
        XCTAssertEqual(state.filteredReviews.map(\.id), ["r1"])
        state.searchQuery = ""
        XCTAssertFalse(state.isSearching)
        XCTAssertEqual(state.filteredReviews.count, 2)
    }

    func testAllReviewsSearchMatchesReviewTextOrAppNameAndDropsEmptyGroups() {
        var state = AllReviewsUiState()
        state.groups = [
            makeReviewGroup(appId: "trail", appName: "Trailhead", reviews: [
                CustomerReviewModel(id: "r1", rating: 5, title: "Nice", body: "Works offline"),
                CustomerReviewModel(id: "r2", rating: 2, title: "Slow", body: "Takes forever")
            ]),
            makeReviewGroup(appId: "pocket", appName: "Pocket Notes", reviews: [
                CustomerReviewModel(id: "r3", rating: 4, title: "Good", body: "Offline sync is great")
            ])
        ]

        state.searchQuery = "offline"
        XCTAssertEqual(state.visibleGroups.map(\.appId), ["trail", "pocket"])
        XCTAssertEqual(state.visibleReviewCount, 2)

        state.searchQuery = "pocket"
        XCTAssertEqual(state.visibleGroups.map(\.appId), ["pocket"])
        XCTAssertEqual(state.visibleReviewCount, 1)

        state.searchQuery = "forever"
        state.filter = .unreplied
        XCTAssertEqual(state.visibleGroups.flatMap(\.reviews).map(\.review.id), ["r2"])

        state.searchQuery = "nope"
        XCTAssertTrue(state.visibleGroups.isEmpty)
    }

    func testReplyTemplatesMatchTitleAndBody() {
        var state = ReplyTemplatesUiState()
        state.templates = [
            ReplyTemplateModel(id: "t1", accountId: "a", title: "Thanks", body: "Thank you for the review!"),
            ReplyTemplateModel(id: "t2", accountId: "a", title: "Bug", body: "We fixed the crash in the next update.")
        ]

        state.searchQuery = "crash"
        XCTAssertEqual(state.filteredTemplates.map(\.id), ["t2"])
        state.searchQuery = "thanks"
        XCTAssertEqual(state.filteredTemplates.map(\.id), ["t1"])
    }

    // MARK: - Analytics

    func testAnalyticsReportsSearchCoversCategoriesFavoritesAndHidden() {
        let sut = AnalyticsReportsViewModel(
            appId: "app",
            appName: "App",
            account: account,
            storage: MockKeyStorable(),
            analytics: MockAnalyticsTracker()
        )
        let all = AnalyticsCatalog.sections.flatMap(\.reports)
        guard let navigation = all.first(where: { $0.apiName == "CarPlay Navigation" }) else {
            return XCTFail("CarPlay Navigation is in the catalog")
        }
        sut.toggleHidden(navigation)

        sut.searchQuery = "carplay"

        XCTAssertTrue(sut.isSearching)
        XCTAssertEqual(sut.sections.flatMap(\.reports).map(\.apiName), ["CarPlay App Usage"])
        XCTAssertEqual(sut.hiddenReports.map(\.apiName), ["CarPlay Navigation"])
        XCTAssertEqual(sut.searchResultCount, 2)

        sut.searchQuery = "zzzz"
        XCTAssertEqual(sut.searchResultCount, 0)

        sut.searchQuery = ""
        XCTAssertEqual(sut.searchResultCount, all.count)
    }

    func testAnalyticsReportFilesMatchFileName() {
        let report = AnalyticsCatalogReport(displayName: "Downloads", subtitle: "", apiName: "App Store Downloads", category: .appStoreCommerce)
        var state = AnalyticsReportFilesUiState(appId: "app", appName: "App", report: report, account: account)
        state.itemsByGranularity = [
            .daily: [makeFile("2026-11-01", .daily), makeFile("2026-11-02", .daily)],
            .monthly: [makeFile("2026-10", .monthly)]
        ]

        state.searchQuery = "11-02"
        XCTAssertEqual(state.filteredItems(for: .daily).map(\.displayName), ["2026-11-02"])
        XCTAssertTrue(state.filteredItems(for: .monthly).isEmpty)
        XCTAssertEqual(state.filteredItemCount, 1)

        state.searchQuery = ""
        XCTAssertEqual(state.filteredItemCount, 3)
    }

    // MARK: - Localizations

    func testManageLocalizationsMatchCodeNameAndSubtitle() {
        var state = ManageLocalizationsUiState(appInfoId: "info", primaryLocale: "en-US", account: account)
        state.localizations = [
            AppInfoLocalizationModel(id: "l1", locale: "en-US", name: "Trailhead", subtitle: "Hiking maps"),
            AppInfoLocalizationModel(id: "l2", locale: "pt-BR", name: "Trilha", subtitle: "Mapas de trilha")
        ]

        state.searchQuery = "pt-BR"
        XCTAssertEqual(state.filteredLocalizations.map(\.id), ["l2"])
        state.searchQuery = "hiking"
        XCTAssertEqual(state.filteredLocalizations.map(\.id), ["l1"])
        state.searchQuery = ManageLocalizationsUiState.localeName("pt-BR")
        XCTAssertEqual(state.filteredLocalizations.map(\.id), ["l2"])
    }

    func testVersionLocalizationPickerMatchesCodeAndLanguageName() {
        let localizations = [
            AppStoreLocalizationModel(id: "l1", locale: "en-US"),
            AppStoreLocalizationModel(id: "l2", locale: "ja")
        ]

        XCTAssertEqual(LocalizationPickerSheet.filter(localizations, query: "ja").map(\.id), ["l2"])
        let english = Locale.current.localizedString(forIdentifier: "en-US") ?? "en-US"
        XCTAssertEqual(LocalizationPickerSheet.filter(localizations, query: english).map(\.id), ["l1"])
    }

    // MARK: - Google Play

    func testStoreListingsMatchLanguageCodeAndTitle() {
        var state = GooglePlayStoreListingsUiState(account: account, app: makePlayApp("com.example.one", title: "One"))
        state.section.content = [
            GooglePlayStoreListingModel(language: "en-US", title: "Example", shortDescription: "", fullDescription: "", video: nil),
            GooglePlayStoreListingModel(language: "pt-BR", title: "Exemplo", shortDescription: "", fullDescription: "", video: nil)
        ]

        state.searchQuery = "pt-br"
        XCTAssertEqual(state.filteredListings.map(\.language), ["pt-BR"])
        state.searchQuery = "exemplo"
        XCTAssertEqual(state.filteredListings.map(\.language), ["pt-BR"])
        state.searchQuery = ""
        XCTAssertEqual(state.filteredListings.count, 2)
    }

    func testAppPermissionsPickerMatchesNameOrPackageAndKeepsTheSelectedApp() {
        let apps = [
            makePlayApp("com.example.one", title: "Trailhead"),
            makePlayApp("com.example.two", title: "Pocket Notes")
        ]

        XCTAssertEqual(GooglePlayAppPermissionsSheet.filter(apps, query: "pocket", keeping: nil).map(\.packageName), ["com.example.two"])
        XCTAssertEqual(GooglePlayAppPermissionsSheet.filter(apps, query: "example.one", keeping: nil).map(\.packageName), ["com.example.one"])
        XCTAssertEqual(
            GooglePlayAppPermissionsSheet.filter(apps, query: "pocket", keeping: "com.example.one").map(\.packageName),
            ["com.example.one", "com.example.two"]
        )
    }

    func testBundlePickerMatchesVersionCode() {
        var state = GooglePlayNewReleaseUiState(request: GooglePlayNewReleaseRequest(source: .bundle(track: nil)), track: "internal")
        state.bundles = [
            GooglePlayBundleModel(versionCode: "4306", sha256: nil),
            GooglePlayBundleModel(versionCode: "4200", sha256: nil)
        ]

        state.bundleSearchQuery = "43"
        XCTAssertEqual(state.filteredBundles.map(\.versionCode), ["4306"])
        state.bundleSearchQuery = ""
        XCTAssertEqual(state.filteredBundles.count, 2)
    }

    // MARK: - Messaging

    func testMessagingSearchFiltersTheSelectedTab() {
        var state = MessagingUiState(
            project: FirebaseProjectModel(id: "p", displayName: "p", projectId: "p"),
            account: account
        )
        state.campaigns = [
            CampaignRecord(id: "c1", title: "Black Friday", body: "50% off", imageURL: nil, targetType: .topic, targetValue: "promos",
                           analyticsLabel: nil, messageIds: [], sentAt: Date(), status: .sent, sentCount: 1, failedCount: 0),
            CampaignRecord(id: "c2", title: "Update", body: "New version", imageURL: nil, targetType: .topic, targetValue: "news",
                           analyticsLabel: nil, messageIds: [], sentAt: Date(), status: .sent, sentCount: 1, failedCount: 0)
        ]
        state.reports = [
            DeliveryReportRow(id: "d1", date: "2026-11-01", appId: nil, messagesAccepted: 10, deliveredPercent: 90,
                              collapsedPercent: 0, droppedPercent: 10, analyticsLabel: "promo"),
            DeliveryReportRow(id: "d2", date: "2026-11-02", appId: nil, messagesAccepted: 5, deliveredPercent: 100,
                              collapsedPercent: 0, droppedPercent: 0, analyticsLabel: nil)
        ]

        state.searchQuery = "promo"
        XCTAssertEqual(state.filteredCampaigns.map(\.id), ["c1"])
        XCTAssertEqual(state.searchResultCount, 1)

        state.selectedTab = .reports
        state.searchQuery = "11-02"
        XCTAssertEqual(state.filteredReports.map(\.id), ["d2"])
        XCTAssertEqual(state.searchResultCount, 1)
    }

    // MARK: - User Detail › Visible Apps

    func testVisibleAppsEditorMatchesNameAndBundleId() {
        var state = UserDetailUiState(
            user: UserModel(id: "u", firstName: "Ana", lastName: nil, email: nil, roles: [], allAppsVisible: false,
                            provisioningAllowed: false, isPending: false, expirationDate: nil),
            allAppsVisible: false,
            provisioningAllowed: false
        )
        state.availableApps = [
            AppInfo(id: "a1", name: "Trailhead", bundleId: "com.example.trail"),
            AppInfo(id: "a2", name: "Pocket Notes", bundleId: "com.example.pocket")
        ]

        state.visibleAppsSearchQuery = "pocket"
        XCTAssertEqual(state.filteredAvailableApps.map(\.id), ["a2"])
        state.visibleAppsSearchQuery = "com.example"
        XCTAssertEqual(state.filteredAvailableApps.count, 2)
    }

    // MARK: - Helpers

    private func makeGroup(id: String, name: String, isInternal: Bool) -> BetaGroupModel {
        BetaGroupModel(
            id: id, name: name, isInternalGroup: isInternal, createdDate: nil, hasAccessToAllBuilds: false,
            isPublicLinkEnabled: false, publicLink: nil, publicLinkId: nil, publicLinkLimit: nil,
            isPublicLinkLimitEnabled: false, isFeedbackEnabled: true, testerCount: nil, buildCount: nil
        )
    }

    private func makeReviewGroup(appId: String, appName: String, reviews: [CustomerReviewModel]) -> AllReviewsAppGroup {
        let app = AppModel(id: appId, name: appName, bundleId: "b.\(appId)", accountId: "acc")
        let rows = reviews.map { review in
            DashboardReview(review: review, provider: .apple, accountId: "acc", appId: appId, appName: appName,
                            iconUrl: nil, platform: nil, target: .appStore(app), account: nil)
        }
        return AllReviewsAppGroup(provider: .apple, accountId: "acc", appId: appId, appName: appName, iconUrl: nil,
                                  platform: nil, target: .appStore(app), account: nil, reviews: rows)
    }

    private func makeFile(_ name: String, _ granularity: AnalyticsGranularity) -> AnalyticsFileItem {
        AnalyticsFileItem(id: "/tmp/\(name).csv", url: URL(fileURLWithPath: "/tmp/\(name).csv"), granularity: granularity,
                          displayName: name, downloadDate: Date(), sizeBytes: 10)
    }

    private func makePlayApp(_ packageName: String, title: String) -> GooglePlayAppItem {
        GooglePlayAppItem(id: packageName, packageName: packageName, title: title, isManuallyAdded: false)
    }
}
