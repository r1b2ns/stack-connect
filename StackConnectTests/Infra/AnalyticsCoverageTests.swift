import XCTest
import StackProtocols
import UserNotifications
@testable import StackConnect

/// The analytics added for coverage gaps: shared dimensions and buckets,
/// `error_shown` de-duplication, search sessions, deep-link sources, the
/// notification permission flow, the offline banner and screen-less actions.
@MainActor
final class AnalyticsCoverageTests: XCTestCase {

    // MARK: - Buckets

    func testDurationBuckets() {
        XCTAssertEqual(AnalyticsDurationBucket(seconds: 0), .under5s)
        XCTAssertEqual(AnalyticsDurationBucket(seconds: 4.99), .under5s)
        XCTAssertEqual(AnalyticsDurationBucket(seconds: 5), .from5To15s)
        XCTAssertEqual(AnalyticsDurationBucket(seconds: 15), .from15To30s)
        XCTAssertEqual(AnalyticsDurationBucket(seconds: 30), .from30To60s)
        XCTAssertEqual(AnalyticsDurationBucket(seconds: 60), .over60s)
        XCTAssertEqual(AnalyticsDurationBucket(duration: .milliseconds(14_900)), .from5To15s)
    }

    func testCountBuckets() {
        XCTAssertEqual([0, 1, 2, 5, 6, 20, 21, 500].map { AnalyticsCountBucket(count: $0).rawValue },
                       ["0", "1", "2_5", "2_5", "6_20", "6_20", "21_plus", "21_plus"])
    }

    func testDimensionRawValuesAreStableSnakeCase() {
        let raws = AnalyticsErrorPresentation.allCases.map(\.rawValue)
            + AnalyticsDurationBucket.allCases.map(\.rawValue)
            + SyncTrigger.allCases.map(\.rawValue)
            + DeepLinkSource.allCases.map(\.rawValue)
            + AnalyticsDeepLinkDestination.allCases.map(\.rawValue)
            + AnalyticsTrackKind.allCases.map(\.rawValue)
            + AnalyticsReleaseWriteKind.allCases.map(\.rawValue)
            + AnalyticsNavigationOrigin.allCases.map(\.rawValue)
            + AnalyticsSidebarDestination.allCases.map(\.rawValue)
            + AnalyticsUILayout.allCases.map(\.rawValue)
            + AnalyticsReviewsFilter.allCases.map(\.rawValue)
            + AnalyticsDeploymentReviewSource.allCases.map(\.rawValue)
            + AnalyticsErrorField.allCases.map(\.rawValue)
            + FirebaseServiceAccountKeyIssue.Code.allCases.map(\.rawValue)
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z0-9][a-z0-9_]*$", options: .regularExpression), raw)
        }
    }

    func testSplitViewDimensionsFitFirebaseLimits() {
        let raws = AnalyticsNavigationOrigin.allCases.map(\.rawValue)
            + AnalyticsSidebarDestination.allCases.map(\.rawValue)
            + AnalyticsUILayout.allCases.map(\.rawValue)
            + AnalyticsReviewsFilter.allCases.map(\.rawValue)
            + [AnalyticsScreen.releaseQueueInReview, .releaseQueueAwaitingRelease].map(\.rawValue)
            + [AnalyticsAction.navigate, .find].map(\.rawValue)
        for raw in raws {
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        // User property values are capped at 36 characters.
        for layout in AnalyticsUILayout.allCases {
            XCTAssertEqual(FirebaseAnalyticsPayload.userProperty(name: AnalyticsUserProperty.uiLayout.rawValue, value: layout.rawValue)?.value,
                           layout.rawValue)
        }
    }

    func testNavigateEventPayloadPassesUnchanged() throws {
        let event = AnalyticsEvent.navigate(to: .account(id: "acc", section: .certificates), from: .menuCommand)

        let payload = try XCTUnwrap(FirebaseAnalyticsPayload.make(from: event))

        XCTAssertEqual(payload.name, "action")
        XCTAssertEqual(payload.parameters["destination"] as? String, "account_certificates")
        XCTAssertEqual(payload.parameters["source"] as? String, "menu_command")
        XCTAssertEqual(payload.parameters["action_name"] as? String, "navigate")
    }

    // MARK: - Screen-less actions

    func testActionWithoutScreenOmitsScreenName() {
        let event = AnalyticsEvent.action(.offlineBannerShown, on: nil, parameters: ["screen_name": .string("spoofed")])

        XCTAssertEqual(event.parameters, ["action_name": .string("offline_banner_shown")])
    }

    func testOfflineBannerIsTrackedOnlyWhenShown() {
        let analytics = MockAnalyticsTracker()

        OfflineBannerModifier.trackBannerIfShown(isConnected: true, with: analytics)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)

        OfflineBannerModifier.trackBannerIfShown(isConnected: false, with: analytics)
        XCTAssertEqual(analytics.actions(of: .offlineBannerShown).count, 1)
        XCTAssertNil(analytics.trackedEvents.first?.parameters["screen_name"])
    }

    // MARK: - error_shown

    func testErrorShownIsSentOncePerDistinctMessage() {
        let analytics = MockAnalyticsTracker()
        var deduplicator = ErrorShownDeduplicator()

        for message in ["Offline", "Offline", "Offline", "Server down", "Server down", "Offline"] {
            StackTrackErrorShownModifier.reportIfNeeded(
                message: message,
                presentation: .inline,
                category: .network,
                on: .googlePlayTracks,
                deduplicator: &deduplicator,
                with: analytics
            )
        }

        XCTAssertEqual(analytics.errorShownEvents.count, 3, "Re-renders of the same error don't count again")
    }

    func testErrorShownCarriesScreenPresentationAndCategoryButNeverTheMessage() {
        let event = AnalyticsEvent.errorShown(on: .googlePlayTracks, presentation: .fullScreen, category: .forbidden)

        XCTAssertEqual(event.name, "error_shown")
        XCTAssertEqual(event.parameters, [
            "screen_name": .string("google_play_tracks"),
            "presentation": .string("full_screen"),
            "error_category": .string("forbidden")
        ])
    }

    func testErrorShownWithoutScreenOrCategoryOmitsThem() {
        let event = AnalyticsEvent.errorShown(on: nil, presentation: .inline, category: nil)

        XCTAssertEqual(event.parameters, ["presentation": .string("inline")])
    }

    func testShareErrorTapNeedsATrackedScreen() {
        let analytics = MockAnalyticsTracker()

        StackTrackShareTapModifier.trackTap(on: nil, with: analytics)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)

        StackTrackShareTapModifier.trackTap(on: .appList, with: analytics)
        XCTAssertEqual(analytics.taps(of: .shareError).first?.parameters["screen_name"], .string("app_list"))
    }

    /// "Ask an Admin" on a code host permission error: its own button, with
    /// the host and the permission only (never the message or the
    /// repository), and only on a tracked screen.
    func testSharePermissionRequestTapNeedsATrackedScreenAndCarriesNoMessage() throws {
        let analytics = MockAnalyticsTracker()
        let request = CodeHostPermissionRequest(kind: .runPipelines, host: .github, repositoryPath: "octo/secret-repo")
        let parameters = StackPermissionRequestShareLink.analyticsParameters(request)

        StackTrackShareTapModifier.trackTap(.sharePermissionRequest, parameters: parameters, on: nil, with: analytics)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)

        StackTrackShareTapModifier.trackTap(.sharePermissionRequest, parameters: parameters, on: .codeReadOnlyToken, with: analytics)
        let event = try XCTUnwrap(analytics.taps(of: .sharePermissionRequest).first)
        XCTAssertEqual(event.parameters["screen_name"], .string("code_read_only_token"))
        XCTAssertEqual(event.parameters["permission"], .string("run_pipelines"))
        let values = event.parameters.values.map { "\($0)" }.joined()
        XCTAssertFalse(values.contains("octo"), "Never the repository")
        XCTAssertFalse(values.contains("apps.apple.com"), "Never the message")
        XCTAssertTrue(AnalyticsButton.allCases.contains(.sharePermissionRequest))
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
    }

    func testErrorCategoryParametersForAnyError() {
        XCTAssertEqual(AnalyticsErrorCategory.parameters(for: nil), [:])
        XCTAssertEqual(AnalyticsErrorCategory.parameters(for: URLError(.notConnectedToInternet)), ["error_category": .string("network")])
        XCTAssertEqual(AnalyticsErrorCategory(connectionError: GooglePlayReleaseWriteError.denied("No")), .forbidden)
        XCTAssertEqual(AnalyticsErrorCategory(connectionError: GooglePlayReleaseWriteError.missingCredentials), .invalidCredentials)
    }

    // MARK: - Search

    func testSearchIsReportedOncePerSessionWithABucketedCount() {
        let session = SearchAnalyticsSession()

        session.queryChanged("sec")
        session.resultCountChanged(7)
        let first = session.commit(on: .appList)
        session.queryChanged("secret app")
        session.resultCountChanged(1)
        let again = session.commit(on: .appList)

        XCTAssertEqual(first?.parameters, [
            "action_name": .string("search"),
            "screen_name": .string("app_list"),
            "result_count_bucket": .string("6_20")
        ], "Never the query")
        XCTAssertNil(again, "Refining the same search is the same session")
    }

    func testClearingTheQueryStartsANewSession() {
        let session = SearchAnalyticsSession()

        session.queryChanged("a")
        XCTAssertNotNil(session.commit(on: .devicesList))
        session.queryChanged("")
        XCTAssertNil(session.commit(on: .devicesList), "No search while the field is empty")
        session.queryChanged("b")
        session.resultCountChanged(0)

        XCTAssertEqual(session.commit(on: .devicesList)?.parameters["result_count_bucket"], .string("0"))
    }

    func testWhitespaceOnlyQueryIsNotASearch() {
        let session = SearchAnalyticsSession()

        session.queryChanged("   ")

        XCTAssertNil(session.commit(on: .userAccess))
    }

    // MARK: - Deep links

    func testDeepLinkSourceOfAnOpenedURL() throws {
        let widget = try XCTUnwrap(URL(string: "stackconnect://reviews?source=widget"))
        let plain = try XCTUnwrap(URL(string: "stackconnect://reviews"))

        XCTAssertEqual(DeepLinkSource(openedURL: widget), .widget)
        XCTAssertEqual(DeepLinkSource(openedURL: plain), .url)
        XCTAssertEqual(DeepLink(url: widget), .reviews, "The marker doesn't change the route")
    }

    func testWidgetRowLinksAreMarkedAndKeepTheirRoute() {
        let link = DeepLink.app(accountId: "acc", appId: "123").url

        let marked = WidgetLinkSource.marked(link)

        XCTAssertEqual(DeepLinkSource(openedURL: marked), .widget)
        XCTAssertEqual(DeepLink(url: marked), .app(accountId: "acc", appId: "123"))
        XCTAssertEqual(WidgetLinkSource.marked(marked), marked, "Marking twice adds nothing")
    }

    /// Regression: a tap on a no-account widget was a plain `widget` open of
    /// the Home, so it couldn't be measured on its own.
    func testNoAccountWidgetOpensTheHomeWithItsOwnSource() throws {
        let url = try XCTUnwrap(WidgetLinkSource.connectAccountURL)

        XCTAssertEqual(DeepLinkSource(openedURL: url), .widgetConnectAccount)
        XCTAssertEqual(DeepLinkSource.widgetConnectAccount.rawValue, "widget_connect_account")
        XCTAssertEqual(WidgetLinkSource.connectAccountValue, DeepLinkSource.widgetConnectAccountQueryValue,
                       "The extension and the app agree on the value")
        XCTAssertEqual(DeepLink(url: url), .home, "The marker doesn't change the route")
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: url), .home)
        XCTAssertEqual(DeepLinkSource(openedURL: try XCTUnwrap(URL(string: "stackconnect://home?source=widget"))), .widget,
                       "Other widget taps keep their source")
        XCTAssertEqual(DeepLinkSource(openedURL: try XCTUnwrap(URL(string: "stackconnect://home?source=other"))), .url)
    }

    func testRouterTracksANoAccountWidgetOpen() throws {
        let analytics = MockAnalyticsTracker()
        let router = DeepLinkRouter(analytics: analytics)
        let url = try XCTUnwrap(WidgetLinkSource.connectAccountURL)

        router.open(url, source: DeepLinkSource(openedURL: url))

        XCTAssertEqual(analytics.trackedEvents, [
            AnalyticsEvent(name: "app_opened_from", parameters: [
                "source": .string("widget_connect_account"),
                "destination": .string("home")
            ])
        ])
        XCTAssertEqual(router.pending, url)
    }

    func testDeepLinkDestinationIsTheRouteKindOnly() throws {
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.home.url), .home)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.reviews.url), .reviews)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.networkAudit.url), .networkAudit)
        XCTAssertEqual(AnalyticsDeepLinkDestination.networkAudit.rawValue, "network_audit")
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.testFlight.url), .testFlight)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.remoteConfig.url), .remoteConfig)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.certificates.url), .certificates)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.app(accountId: "a", appId: "b").url), .app)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.review(accountId: "a", appId: "b", reviewId: "c").url), .review)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.reimport(accountId: "a").url), .reimport)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: try XCTUnwrap(URL(string: "https://example.com"))), .unknown)
    }

    func testRouterTracksExternalOpensOnly() {
        let analytics = MockAnalyticsTracker()
        let router = DeepLinkRouter(analytics: analytics)
        let link = DeepLink.review(accountId: "secret-account", appId: "42", reviewId: "r1").url

        router.open(link, source: .notification)
        router.open(DeepLink.reimport(accountId: "acc").url)

        XCTAssertEqual(analytics.trackedEvents, [
            AnalyticsEvent(name: "app_opened_from", parameters: [
                "source": .string("notification"),
                "destination": .string("review")
            ])
        ], "In-app links are not tracked; ids never are")
        XCTAssertEqual(router.pending, DeepLink.reimport(accountId: "acc").url, "Routing is unchanged")
    }

    /// An App Store In-App Event open is a plain URL open.
    func testRouterTracksANetworkAuditOpenFromAURL() throws {
        let analytics = MockAnalyticsTracker()
        let router = DeepLinkRouter(analytics: analytics)
        let url = try XCTUnwrap(URL(string: "stackconnect://network-audit"))

        router.open(url, source: DeepLinkSource(openedURL: url))

        XCTAssertEqual(analytics.trackedEvents, [
            AnalyticsEvent(name: "app_opened_from", parameters: [
                "source": .string("url"),
                "destination": .string("network_audit")
            ])
        ])
        XCTAssertEqual(router.pending, url)
    }

    /// An App Shortcut opens through the router, tracked with its own source.
    func testShortcutOpensTrackTheShortcutSource() {
        let analytics = MockAnalyticsTracker()
        let router = DeepLinkRouter(analytics: analytics)

        ShortcutDeepLinkOpener.open(.testFlight, router: router)

        XCTAssertEqual(analytics.trackedEvents, [
            AnalyticsEvent(name: "app_opened_from", parameters: [
                "source": .string("shortcut"),
                "destination": .string("testflight")
            ])
        ])
        XCTAssertEqual(router.pending, DeepLink.testFlight.url)
    }

    // MARK: - Growth screens (flag `accountCategories`)

    /// Every Growth screen, its new buttons and its publish action: stable
    /// snake_case values that fit Firebase's limits.
    func testGrowthScreensButtonsAndActionsAreTrackable() {
        let screens: [AnalyticsScreen] = [
            .growthProjectList, .growthProjectDetail, .growthFlags, .growthFlagDetail,
            .growthFlagEdit, .growthAudiences, .growthAudienceEdit, .growthMetrics
        ]
        let buttons: [AnalyticsButton] = [.flags, .flag, .audiences, .audience, .metrics, .showArchived, .hideArchived]
        let raws = screens.map(\.rawValue) + buttons.map(\.rawValue) + [AnalyticsAction.publishGrowthFlags.rawValue]
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertTrue(screens.allSatisfy(AnalyticsScreen.allCases.contains))
        XCTAssertEqual(Set(screens.map(\.rawValue)).count, screens.count)
    }

    /// Projects: screens, buttons, actions and the sidebar
    /// destination are stable snake_case values that fit Firebase's limits
    /// and collide with nothing.
    func testProjectsAreTrackable() {
        let screens: [AnalyticsScreen] = [.projects, .projectDetail, .projectEditor, .projectItemPicker, .projectMoveToGroup,
                                          .projectMoveIntoGroup, .projectsIntro]
        let buttons: [AnalyticsButton] = [.projects, .linkItems, .projectItem, .createProject, .moveExistingProjects,
                                          .favorite, .unfavorite, .remove, .done, .back, .discard, .keepEditing]
        let actions: [AnalyticsAction] = [.createProject, .updateProject, .deleteProject]
        let raws = screens.map(\.rawValue) + buttons.map(\.rawValue) + actions.map(\.rawValue)
            + [AnalyticsSidebarDestination.projects.rawValue]
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertEqual(Set(AnalyticsScreen.allCases.map(\.rawValue)).count, AnalyticsScreen.allCases.count)
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
        XCTAssertEqual(Set(AnalyticsAction.allCases.map(\.rawValue)).count, AnalyticsAction.allCases.count)
        XCTAssertEqual(AnalyticsSidebarDestination(.projects), .projects)
        XCTAssertEqual(AnalyticsButton.unfavorite.rawValue, "unfavorite")
        XCTAssertEqual(AnalyticsButton.keepEditing.rawValue, "keep_editing")
        XCTAssertEqual(AnalyticsScreen.projectMoveToGroup.rawValue, "project_move_to_group")
        XCTAssertEqual(AnalyticsScreen.projectMoveIntoGroup.rawValue, "project_move_into_group")
        XCTAssertEqual(AnalyticsButton.moveExistingProjects.rawValue, "move_existing_projects")
        XCTAssertEqual(AnalyticsScreen.projectsIntro.rawValue, "projects_intro")
    }

    /// The Remote Config rule builder: its new button and action are stable
    /// snake_case values that fit Firebase's limits, and the action carries
    /// the condition count only.
    func testRemoteConfigConditionBuilderIsTrackable() throws {
        let raws = [AnalyticsButton.addRule.rawValue, AnalyticsAction.createRemoteConfigCondition.rawValue,
                    AnalyticsAction.updateRemoteConfigCondition.rawValue,
                    AnalyticsScreen.remoteConfigAddCondition.rawValue, AnalyticsScreen.remoteConfigEditCondition.rawValue]
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertTrue(AnalyticsButton.allCases.contains(.addRule))
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
        XCTAssertEqual(Set(AnalyticsAction.allCases.map(\.rawValue)).count, AnalyticsAction.allCases.count)

        let event = AnalyticsEvent.action(.createRemoteConfigCondition, on: .remoteConfigAddCondition, result: .success, parameters: [
            AnalyticsParameterKey.conditionCount: .int(2)
        ])
        let payload = try XCTUnwrap(FirebaseAnalyticsPayload.make(from: event))

        XCTAssertEqual(payload.parameters["action_name"] as? String, "create_remote_config_condition")
        XCTAssertEqual(Set(payload.parameters.keys), ["action_name", "screen_name", "result", "condition_count"])
    }

    func testRemoteConfigHistoryIsTrackable() {
        let raws = [AnalyticsScreen.remoteConfigVersions, .remoteConfigVersionDetail, .remoteConfigValueDiff, .remoteConfigVersionContents,
                    .remoteConfigVersionParameter, .remoteConfigComparison, .remoteConfigChangeDetail, .remoteConfigVersionPicker].map(\.rawValue)
            + [AnalyticsButton.reloadList, .openValue, .viewContents, .openVersion, .viewJSONDiff, .selectVersions, .compareVersions, .compareWithCurrent,
               .chooseVersion, .newerVersion, .olderVersion].map(\.rawValue)
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
    }

    /// Each row of the Growth project menu reports its own tap.
    func testEveryGrowthMenuSectionHasItsOwnTap() {
        let buttons = GrowthMenuSection.allCases.map(\.analyticsButton)

        XCTAssertEqual(Set(buttons).count, GrowthMenuSection.allCases.count)
        XCTAssertFalse(buttons.contains(.select), "No generic fallback")
    }

    /// The publish action of the Growth screens carries counts and the
    /// service only, like Remote Config's.
    func testGrowthPublishPayloadCarriesNoKeysOrValues() throws {
        let event = AnalyticsEvent.action(.publishGrowthFlags, on: .growthFlags, result: .success, parameters: [
            AnalyticsParameterKey.count: .int(3),
            AnalyticsParameterKey.conditionCount: .int(1),
            AnalyticsParameterKey.kind: .string("firebase")
        ])

        let payload = try XCTUnwrap(FirebaseAnalyticsPayload.make(from: event))

        XCTAssertEqual(payload.parameters["action_name"] as? String, "publish_growth_flags")
        XCTAssertEqual(payload.parameters["screen_name"] as? String, "growth_flags")
        XCTAssertEqual(Set(payload.parameters.keys), ["action_name", "screen_name", "result", "count", "condition_count", "kind"])
    }

    // MARK: - Stores screens (flag `accountCategories`)

    /// Every Stores screen and its new buttons: stable snake_case values that
    /// fit Firebase's limits.
    func testStoresScreensAndButtonsAreTrackable() {
        let screens: [AnalyticsScreen] = [
            .storeAppList, .storeAppDetail, .storeReleases, .storeReleaseDetail, .storeBuilds,
            .storeTesterGroups, .storeListings, .storeListingDetail, .teamMembers, .teamMemberDetail
        ]
        let buttons: [AnalyticsButton] = [
            .releases, .builds, .team, .teamMember, .testerGroup, .storePage, .manageRelease,
            .manageUsers, .editListing, .editMember, .addDeveloperId
        ]
        let raws = screens.map(\.rawValue) + buttons.map(\.rawValue)
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertTrue(screens.allSatisfy(AnalyticsScreen.allCases.contains))
        XCTAssertTrue(buttons.allSatisfy(AnalyticsButton.allCases.contains))
        XCTAssertEqual(Set(screens.map(\.rawValue)).count, screens.count)
        XCTAssertEqual(Set(buttons.map(\.rawValue)).count, buttons.count)
    }

    /// Each row of the Stores app menu reports its own tap.
    func testEveryStoreMenuSectionHasItsOwnTap() {
        let buttons = StoreMenuSection.allCases.map(\.analyticsButton)

        XCTAssertEqual(Set(buttons).count, StoreMenuSection.allCases.count)
        XCTAssertFalse(buttons.contains(.select), "No generic fallback")
    }

    // MARK: - Push

    /// Settings › Push and Settings › Push › GitHub: stable snake_case
    /// screens and row taps that fit Firebase's limits.
    func testPushScreensAndButtonsAreTrackable() {
        let screens: [AnalyticsScreen] = [.pushSettings, .pushSettingsGitHub, .pushSettingsGitLab, .pushSettingsAzureDevOps,
                                          .pushSettingsAppStoreConnect, .pushSettingsGooglePlay, .projectPushSettings]
        let buttons: [AnalyticsButton] = [.pushSettings, .pushSettingsGitHub, .pushSettingsGitLab, .pushSettingsAzureDevOps,
                                          .pushSettingsAppStoreConnect, .pushSettingsGooglePlay, .accountPushSettings,
                                          .projectPush, .repositoryPush, .appPush]
        let actions: [AnalyticsAction] = [.enableAppStorePush, .disableAppStorePush, .sendAppStorePushTest, .recreateAppStorePush,
                                          .enableRevenueAlerts, .disableRevenueAlerts]
        for raw in screens.map(\.rawValue) + buttons.map(\.rawValue) + actions.map(\.rawValue) {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertTrue(screens.allSatisfy(AnalyticsScreen.allCases.contains))
        XCTAssertTrue(buttons.allSatisfy(AnalyticsButton.allCases.contains))
        XCTAssertEqual(AnalyticsScreen.pushSettingsGitHub.rawValue, "push_settings_github")
        XCTAssertEqual(AnalyticsButton.pushSettingsGitHub.rawValue, "push_settings_github")
        XCTAssertEqual(AnalyticsScreen.pushSettingsGitLab.rawValue, "push_settings_gitlab")
        XCTAssertEqual(AnalyticsButton.pushSettingsGitLab.rawValue, "push_settings_gitlab")
        XCTAssertEqual(AnalyticsScreen.pushSettingsAzureDevOps.rawValue, "push_settings_azure_devops")
        XCTAssertEqual(AnalyticsButton.pushSettingsAzureDevOps.rawValue, "push_settings_azure_devops")
        XCTAssertEqual(AnalyticsScreen.projectPushSettings.rawValue, "project_push_settings")
        XCTAssertEqual(AnalyticsButton.projectPush.rawValue, "project_push")
        XCTAssertEqual(AnalyticsButton.repositoryPush.rawValue, "repository_push")
        XCTAssertEqual(AnalyticsButton.appPush.rawValue, "app_push")
        XCTAssertEqual(Set(AnalyticsScreen.allCases.map(\.rawValue)).count, AnalyticsScreen.allCases.count)
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
    }

    // MARK: - Tip jar

    /// `purchase_tip` / tip `load` payloads: product ID, outcome and error
    /// category only — never a price, receipt or transaction identifier.
    func testTipJarPayloadsCarryOnlyFixedValues() throws {
        let failure = try XCTUnwrap(FirebaseAnalyticsPayload.make(from: .purchaseTip(
            productID: TipJarCatalog.Tip.coffee.rawValue, result: .failure, errorCategory: .network
        )))
        XCTAssertEqual(Set(failure.parameters.keys), ["action_name", "screen_name", "result", "product_id", "error_category"])
        XCTAssertEqual(failure.parameters["error_category"] as? String, "network")

        let deferred = try XCTUnwrap(FirebaseAnalyticsPayload.make(from: .purchaseTip(
            productID: TipJarCatalog.Tip.coffee.rawValue, result: .success, isDeferred: true
        )))
        XCTAssertEqual(Set(deferred.parameters.keys), ["action_name", "result", "product_id", "trigger"])
        XCTAssertEqual(deferred.parameters["trigger"] as? String, "background")

        let load = try XCTUnwrap(FirebaseAnalyticsPayload.make(from: .action(
            .load, on: .tipJar, result: .failure, parameters: AnalyticsErrorCategory.unknown.parameters
        )))
        XCTAssertEqual(Set(load.parameters.keys), ["action_name", "screen_name", "result", "error_category"])
    }

    // MARK: - Notification permission

    func testGrantedPromptIsTrackedAndSetsTheUserProperty() async {
        let center = MockNotificationAuthorizationCenter(status: .notDetermined, grant: .success(true))
        let analytics = MockAnalyticsTracker()
        let sut = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics)

        let allowed = await sut.requestAuthorization(options: [.alert])

        XCTAssertTrue(allowed)
        XCTAssertEqual(center.requestCount, 1)
        XCTAssertEqual(analytics.results(of: .requestNotificationPermission), [.success])
        XCTAssertNil(analytics.trackedEvents.first?.parameters["screen_name"])
        XCTAssertEqual(analytics.userPropertyUpdates, [[.notificationsEnabled: "true"]])
    }

    func testDeniedPromptIsTrackedAsCancelled() async {
        let center = MockNotificationAuthorizationCenter(status: .notDetermined, grant: .success(false))
        let analytics = MockAnalyticsTracker()
        let sut = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics)

        await sut.requestAuthorization(options: [.alert])

        XCTAssertEqual(analytics.results(of: .requestNotificationPermission), [.cancelled])
        XCTAssertEqual(analytics.userPropertyUpdates, [[.notificationsEnabled: "false"]])
    }

    func testFailedPromptIsTrackedAsFailure() async {
        let center = MockNotificationAuthorizationCenter(status: .notDetermined, grant: .failure(URLError(.unknown)))
        let analytics = MockAnalyticsTracker()
        let sut = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics)

        let allowed = await sut.requestAuthorization(options: [.alert])

        XCTAssertFalse(allowed)
        XCTAssertEqual(analytics.results(of: .requestNotificationPermission), [.failure])
    }

    func testAnsweredPromptIsNotShownAgainButRefreshesTheProperty() async {
        let center = MockNotificationAuthorizationCenter(status: .provisional, grant: .success(true))
        let analytics = MockAnalyticsTracker()
        let sut = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics)

        let allowed = await sut.requestAuthorization(options: [.alert])
        center.status = .denied
        await sut.refreshUserProperty()

        XCTAssertTrue(allowed)
        XCTAssertEqual(center.requestCount, 0)
        XCTAssertTrue(analytics.trackedEvents.isEmpty, "No prompt, no event")
        XCTAssertEqual(analytics.userPropertyUpdates, [[.notificationsEnabled: "true"], [.notificationsEnabled: "false"]])
    }
}

// MARK: - Crashlytics

/// Crashlytics follows the analytics opt-out through `AnalyticsService`: its
/// collection switch and non-fatals go through the same gate as events.
@MainActor
final class CrashlyticsGatingTests: XCTestCase {

    private var defaults: UserDefaults!
    private var settings: AppSettings!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: "CrashlyticsGatingTests.\(UUID().uuidString)")
        settings = AppSettings(defaults: defaults)
    }

    override func tearDown() async throws {
        defaults = nil
        settings = nil
        try await super.tearDown()
    }

    private func makeService(client: MockCrashlyticsClient) -> AnalyticsService {
        AnalyticsService(providers: [CrashlyticsProvider(client: client)], settings: settings)
    }

    func testLaunchAppliesTheOptOutToCrashlytics() {
        let client = MockCrashlyticsClient()
        settings.setEnabled(false, for: .analyticsEnabled)

        makeService(client: client).applyCollectionSetting()

        XCTAssertEqual(client.collectionCalls, [false])
    }

    func testOptOutAndOptInSwitchCrashlyticsCollection() async {
        let client = MockCrashlyticsClient()
        let service = makeService(client: client)

        service.setEnabled(false)
        await service.pendingFlush?.value
        service.setEnabled(true)

        XCTAssertEqual(client.collectionCalls, [false, true])
    }

    func testNonFatalsAreGatedAndScrubbed() {
        let client = MockCrashlyticsClient()
        let service = makeService(client: client)
        let error = NSError(domain: "StackConnect.Server", code: 503, userInfo: [
            NSLocalizedDescriptionKey: "Account Secret Team failed",
            NSURLErrorFailingURLStringErrorKey: "https://example.com/apps/com.secret.app"
        ])

        service.recordNonFatal(error, category: .validation)
        XCTAssertTrue(client.recorded.isEmpty, "Expected user-side categories are never recorded")

        service.recordNonFatal(error, category: .server)
        let recorded = client.recorded.first
        XCTAssertEqual(recorded?.domain, "StackConnect.Server")
        XCTAssertEqual(recorded?.code, 503)
        XCTAssertEqual(recorded?.userInfo as? [String: String], ["error_category": "server"], "userInfo is replaced, never forwarded")

        service.setEnabled(false)
        service.recordNonFatal(error, category: .unknown)
        XCTAssertEqual(client.recorded.count, 1, "Nothing is recorded for an opted-out user")
    }

    func testCrashlyticsProviderSendsNoEvents() {
        let client = MockCrashlyticsClient()
        let service = makeService(client: client)

        service.track(.screenView(.home))

        XCTAssertTrue(client.recorded.isEmpty)
        XCTAssertTrue(client.collectionCalls.isEmpty)
    }

    func testFirebaseShipsAnalyticsAndCrashlyticsTogether() {
        let providers = AnalyticsBootstrap.firebaseProviders()

        XCTAssertTrue(providers.contains { $0 is FirebaseAnalyticsProvider })
        XCTAssertTrue(providers.contains { $0 is CrashlyticsProvider })
    }

    func testFirebaseIsNeverUsedInUnitTestHosts() {
        let processInfo = ProcessInfo.processInfo

        XCTAssertFalse(AnalyticsBootstrap.shouldUseFirebase(bundle: .main, processInfo: processInfo),
                       "Neither Analytics nor Crashlytics is set up while hosting tests")
    }
}

// MARK: - Mocks

/// `@unchecked Sendable`: state is guarded by `lock`.
private final class MockCrashlyticsClient: CrashlyticsClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _collectionCalls: [Bool] = []
    private var _recorded: [NSError] = []

    var collectionCalls: [Bool] { lock.withLock { _collectionCalls } }
    var recorded: [NSError] { lock.withLock { _recorded } }

    func setCollectionEnabled(_ enabled: Bool) {
        lock.withLock { _collectionCalls.append(enabled) }
    }

    func record(_ error: NSError) {
        lock.withLock { _recorded.append(error) }
    }
}

/// `@unchecked Sendable`: state is guarded by `lock`.
private final class MockNotificationAuthorizationCenter: NotificationAuthorizationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: UNAuthorizationStatus
    private var _requestCount = 0
    private let grant: Result<Bool, Error>

    var status: UNAuthorizationStatus {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }
    var requestCount: Int { lock.withLock { _requestCount } }

    init(status: UNAuthorizationStatus, grant: Result<Bool, Error>) {
        self._status = status
        self.grant = grant
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        lock.withLock { _requestCount += 1 }
        let granted = try grant.get()
        status = granted ? .authorized : .denied
        return granted
    }

    // MARK: - Accounts (one list, one account settings screen)

    /// The merged screens report on one screen each: the accounts list and
    /// the account settings; the removed screens' names are gone.
    func testAccountScreensAreMerged() {
        XCTAssertEqual(AnalyticsScreen.accountsList.rawValue, "accounts_list")
        XCTAssertEqual(AnalyticsScreen.accountDetail.rawValue, "account_detail")
        XCTAssertNil(AnalyticsScreen(rawValue: "settings_accounts"))
        XCTAssertNil(AnalyticsScreen(rawValue: "account_management"))
        XCTAssertEqual(AnalyticsButton.accountSettings.rawValue, "account_settings")
    }
}
