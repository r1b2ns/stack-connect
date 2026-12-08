#if DEBUG
import Foundation
import StackCoreRust

/// Today's phase 5 attention signals in the fake data mode (plan `today.md`
/// §10), relative to the clock, only while `today` is ON:
/// - an "Apple Distribution: Northwind Labs" certificate of the CI that
///   expires in 9 days, with the two Trailhead profiles it signs;
/// - a crash spike on Trailhead for iOS 4.2.0 (the Firebase project's
///   crash-free users by version, `versionStabilityReport`);
/// - a 1-star Trailhead review written during the spike;
/// - the project "Trailhead Release" linking Trailhead's App Store and
///   Google Play apps, its Firebase project and (with Azure DevOps ON) its
///   Azure DevOps repository: the review is linked to the spike, and with
///   `projects` ON the phased release and the Play rollout are one current
///   release card.
enum FakeTodaySignalsCatalog {

    static let projectId = UUID(uuidString: "5C0FFEE0-0000-4000-8000-000000005A1E") ?? UUID()
    static let projectName = "Trailhead Release"

    static let certificateId = "cert-northwind-labs-ci-distribution"
    static let certificateExpiresInDays: Double = 9
    static let spikeVersion = "4.2.0"
    static let reviewId = "review-trailhead-crash"

    // MARK: - App Store Connect

    /// Adds the expiring certificate, its profiles and the crash review to
    /// Northwind's team.
    static func addSignals(to state: inout FakeAppStoreConnectState, issuerId: String, clock: FakeClock) {
        guard issuerId == FakeAppStoreConnectCatalog.northwindIssuerId else { return }
        let trailhead = FakeAppStoreConnectCatalog.trailhead
        let name = FakeAppStoreConnectCatalog.certificateDisplayName(type: "DISTRIBUTION", team: "Northwind Labs")
        state.certificates.append(CertificateInfo(
            id: certificateId, displayName: name, name: name, certificateType: "DISTRIBUTION", platform: "IOS",
            serialNumber: "5A1E00000000C1D1", expirationDate: clock.iso(daysFromNow: certificateExpiresInDays),
            isActivated: true, certificateContent: FakeAppStoreConnectCatalog.fakeDERBase64(seed: certificateId)
        ))
        let profiles = [("profile-trailhead-ci-store", "Trailhead CI App Store", "IOS_APP_STORE", "5A1E0000-0000-4000-8000-000000000001"),
                        ("profile-trailhead-ci-adhoc", "Trailhead CI Ad Hoc", "IOS_APP_ADHOC", "5A1E0000-0000-4000-8000-000000000002")]
        for (id, profileName, type, uuid) in profiles {
            state.profiles.append(ProvisioningProfileInfo(
                id: id, name: profileName, profileType: type, profileState: "ACTIVE", platform: "IOS",
                uuid: uuid, bundleId: trailhead.bundleId,
                createdDate: clock.iso(daysAgo: 356), expirationDate: clock.iso(daysFromNow: certificateExpiresInDays),
                profileContent: FakeAppStoreConnectCatalog.fakeDERBase64(seed: id)
            ))
        }
        state.reviews[trailhead.id, default: []].append(CustomerReview(
            id: reviewId, rating: 1, title: "Crashes since the update",
            body: "Since 4.2 the app closes when I open an offline map. Lost my track twice on the trail.",
            reviewerNickname: "summit_sam", createdDate: clock.iso(hoursAgo: 2), territory: "USA", response: nil
        ))
    }

    // MARK: - Project

    @MainActor
    static func project(clock: FakeClock, includesGooglePlay: Bool, includesAzureDevOps: Bool) -> ProjectModel {
        var links: [LinkedItemRef] = [
            .appStoreApp(accountId: FakeDataSeeder.AccountID.northwindAppStore, appId: FakeAppStoreConnectCatalog.trailhead.id),
            .firebaseProject(accountId: FakeDataSeeder.AccountID.northwindFirebase, projectId: FakeFirebaseCatalog.trailhead.projectId)
        ]
        if includesGooglePlay {
            links.append(.googlePlayApp(accountId: FakeDataSeeder.AccountID.northwindGooglePlay, packageName: FakeGooglePlayCatalog.trailhead.packageName))
        }
        if includesAzureDevOps {
            links.append(.repository(accountId: FakeDataSeeder.AccountID.northwindAzureDevOps, host: .azureDevOps, path: "northwind/Mobile/Trailhead"))
        }
        return ProjectModel(
            id: projectId,
            name: projectName,
            colorKey: .green,
            links: links.map { ProjectLink(item: $0) },
            dashboard: ProjectDashboardDefaults.configurations(for: links),
            createdAt: clock.date(daysAgo: 20)
        )
    }

    // MARK: - Firebase

    private struct Row {
        let version: String
        let platform: String
        let users: Int
        let crashFree: Double
    }

    /// Crash-free users by app version and platform of the last two weeks:
    /// Trailhead iOS 4.2.0 crashes 3× more than 4.1.2; Mosaic is healthy.
    private static func rows(projectId: String) -> (current: [Row], previous: [Row]) {
        if projectId == FakeFirebaseCatalog.trailhead.projectId {
            return (
                [Row(version: spikeVersion, platform: "iOS", users: 8_420, crashFree: 0.976),
                 Row(version: "4.1.2", platform: "iOS", users: 2_310, crashFree: 0.992),
                 Row(version: "4.2.0", platform: "Android", users: 6_940, crashFree: 0.994),
                 Row(version: "4.1.0", platform: "Android", users: 1_180, crashFree: 0.993)],
                [Row(version: "4.1.2", platform: "iOS", users: 9_860, crashFree: 0.993),
                 Row(version: spikeVersion, platform: "iOS", users: 640, crashFree: 0.975),
                 Row(version: "4.1.0", platform: "Android", users: 7_020, crashFree: 0.994)]
            )
        }
        return (
            [Row(version: "5.1.0", platform: "iOS", users: 12_040, crashFree: 0.996),
             Row(version: "5.0.3", platform: "iOS", users: 3_110, crashFree: 0.995),
             Row(version: "5.1.0", platform: "Android", users: 9_020, crashFree: 0.994),
             Row(version: "5.0.3", platform: "Android", users: 2_030, crashFree: 0.993)],
            [Row(version: "5.0.3", platform: "iOS", users: 14_200, crashFree: 0.995),
             Row(version: "5.0.3", platform: "Android", users: 10_400, crashFree: 0.994)]
        )
    }

    /// The `runReport` answer to `AnalyticsVersionStabilityQuery`: one row
    /// per version, platform and date range (named as the request names
    /// them, else `date_range_0` / `date_range_1`).
    static func versionStabilityReport(_ request: [String: Any], projectId: String) -> [String: Any] {
        let ranges = request["dateRanges"] as? [[String: Any]] ?? []
        let currentName = ranges.first?["name"] as? String ?? "date_range_0"
        let previousName = ranges.dropFirst().first?["name"] as? String ?? "date_range_1"
        let data = rows(projectId: projectId)
        func encode(_ row: Row, range: String) -> [String: Any] {
            ["dimensionValues": [["value": row.version], ["value": row.platform], ["value": range]],
             "metricValues": [["value": String(row.users)], ["value": String(format: "%.4f", row.crashFree)]]]
        }
        let rows = data.current.map { encode($0, range: currentName) } + (ranges.count > 1 ? data.previous.map { encode($0, range: previousName) } : [])
        return [
            "dimensionHeaders": [["name": "appVersion"], ["name": "platform"], ["name": "dateRange"]],
            "metricHeaders": [["name": "activeUsers", "type": "TYPE_INTEGER"], ["name": "crashFreeUsersRate", "type": "TYPE_FLOAT"]],
            "rows": rows,
            "rowCount": rows.count
        ]
    }
}
#endif
