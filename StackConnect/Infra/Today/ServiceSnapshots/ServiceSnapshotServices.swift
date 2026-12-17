import Foundation
import APIProviderFirebase

// MARK: - Cache

/// A service's last answer for one item (an app, a Firebase project), stored
/// under `servicesnapshot.<key>` so Today shows it at once and only asks the
/// service again when it is stale (`TodayServiceSnapshotRefresher`). Carries
/// its account id: `AccountCascadeDeleter` removes an account's entries.
struct ServiceSnapshotEntry: Codable, Sendable {
    let accountId: String
    let key: String
    var payload: Data
    var fetchedAt: Date

    static func storageId(key: String) -> String { "servicesnapshot.\(key)" }
}

/// Reads and writes `ServiceSnapshotEntry`s holding a `Value`. Failures are
/// logged and swallowed: a missing entry only means the next refresh asks
/// the service.
struct ServiceSnapshotCache<Value: Codable>: Sendable {

    let storage: PersistentStorable

    func load(key: String) async -> (value: Value, fetchedAt: Date)? {
        guard let entry = try? await storage.fetch(ServiceSnapshotEntry.self, id: ServiceSnapshotEntry.storageId(key: key)),
              let value = try? JSONDecoder().decode(Value.self, from: entry.payload) else {
            return nil
        }
        return (value, entry.fetchedAt)
    }

    func save(_ value: Value, key: String, accountId: String, at date: Date = Date()) async {
        do {
            let entry = ServiceSnapshotEntry(accountId: accountId, key: key, payload: try JSONEncoder().encode(value), fetchedAt: date)
            try await storage.save(entry, id: ServiceSnapshotEntry.storageId(key: key))
        } catch {
            Log.print.error("[ServiceSnapshot] Cache save failed for \(key, privacy: .private(mask: .hash)): \(error.localizedDescription)")
        }
    }
}

/// The cache keys of the service snapshots.
enum ServiceSnapshotKey {
    static func testFlight(accountId: String, appId: String) -> String {
        "testflight.\(accountId).\(appId)"
    }

    static func downloads(accountId: String, appId: String, period: DownloadsPeriod) -> String {
        "downloads.\(accountId).\(appId).\(period.rawValue)"
    }

    static func remoteConfig(accountId: String, projectId: String) -> String {
        "remoteconfig.\(accountId).\(projectId)"
    }
}

enum ServiceSnapshotError: Error, Equatable {
    /// No stored credentials for the account.
    case noCredentials
    /// A Google sign-in that hasn't granted the scope the call needs.
    case needsGoogleAccess
}

// MARK: - Downloads

/// Which App Store analytics report instance the downloads number sums.
enum DownloadsPeriod: String, CaseIterable, Codable, Hashable {
    /// The latest weekly report (7 days).
    case week
    /// The latest monthly report (a calendar month, about 30 days).
    case month

    var granularity: AnalyticsGranularity {
        switch self {
        case .week:  return .weekly
        case .month: return .monthly
        }
    }
}

/// One App Store app's downloads for a period.
enum AppStoreDownloadsResult: Codable, Hashable, Sendable {
    /// First-time downloads of the report instance processed on `processingDate`.
    case units(Int, processingDate: String?)
    /// The app has no analytics report request: reports were never enabled.
    case reportsNotEnabled
    /// Reports are enabled but Apple hasn't produced this one yet.
    case awaitingData
}

@MainActor
protocol AppStoreDownloadsFetching {
    func downloads(appId: String, account: AccountModel, period: DownloadsPeriod) async throws -> AppStoreDownloadsResult
}

/// Reads App Store Connect's "App Store Downloads" analytics report (the
/// same Analytics Reports API as Analytics → Reports): the request, the
/// report, the latest weekly or monthly instance and its first segment,
/// summing the "Counts" of the "First-time download" rows (Apple's units).
/// Never creates a report request (Analytics → Reports does, on request).
@MainActor
struct AnalyticsReportsDownloadsService: AppStoreDownloadsFetching {

    static let reportName = "App Store Downloads"
    private static let maxDownloadBytes: UInt64 = 50 * 1024 * 1024

    let keychain: KeyStorable

    func downloads(appId: String, account: AccountModel, period: DownloadsPeriod) async throws -> AppStoreDownloadsResult {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw ServiceSnapshotError.noCredentials
        }
        let connection = AppleAccountConnection(credentials: credentials)
        let requests = try await connection.fetchAnalyticsReportRequestsPage(appId: appId, limit: 50, pageToken: nil).requests
        guard let request = requests.first(where: { $0.accessType == AnalyticsAccessType.ongoing.rawValue && !$0.stoppedDueToInactivity })
            ?? requests.first(where: { $0.accessType == AnalyticsAccessType.ongoing.rawValue })
            ?? requests.first else {
            return .reportsNotEnabled
        }
        let reports = try await connection.fetchAnalyticsReportsPage(
            requestId: request.id, filterCategory: AnalyticsCategory.appStoreCommerce.rawValue, limit: 50, pageToken: nil
        ).reports
        let target = Self.normalize(Self.reportName)
        guard let report = reports.first(where: { Self.normalize($0.name) == target }) else { return .awaitingData }
        let instances = try await connection.fetchAnalyticsReportInstancesPage(
            reportId: report.id, filterGranularity: period.granularity.rawValue, limit: 50, pageToken: nil
        ).instances
        guard let instance = instances.max(by: { ($0.processingDate ?? "") < ($1.processingDate ?? "") }) else { return .awaitingData }
        let segments = try await connection.fetchAnalyticsReportSegmentsPage(instanceId: instance.id, limit: 1, pageToken: nil).segments
        guard let segment = segments.first else { return .awaitingData }
        let content = try await connection.downloadAnalyticsSegment(url: segment.url, maxBytes: Self.maxDownloadBytes)
        return .units(Self.firstTimeDownloads(in: content), processingDate: instance.processingDate)
    }

    /// The sum of the "Counts" column over the "First-time download" rows
    /// (every row when the report has no "Download Type" column).
    static func firstTimeDownloads(in content: AnalyticsReportContent) -> Int {
        let headers = content.headers.map { $0.lowercased() }
        guard let countIndex = headers.firstIndex(of: "counts") ?? headers.firstIndex(of: "count") else { return 0 }
        let typeIndex = headers.firstIndex(of: "download type")
        var total = 0.0
        for row in content.rows where countIndex < row.count {
            if let typeIndex {
                guard typeIndex < row.count, row[typeIndex].lowercased().hasPrefix("first") else { continue }
            }
            total += Double(row[countIndex].replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
        }
        return Int(total.rounded())
    }

    private static func normalize(_ value: String) -> String {
        String(String.UnicodeScalarView(value.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
    }
}

// MARK: - TestFlight

/// One App Store app's TestFlight state.
struct TestFlightSummary: Codable, Hashable, Sendable {
    /// The most recently uploaded build.
    var latestBuild: BuildModel?
    var groupCount: Int
    var externalGroupCount: Int
    /// Testers summed over the groups (a tester in two groups counts twice);
    /// `nil` when no group's count could be read.
    var testerCount: Int?
    /// The latest tester feedback of both kinds (crashes, screenshots),
    /// newest first, at most `feedbackLimit` of each (Now's Beta feedback
    /// widget). `nil` in snapshots written before it existed, or when App
    /// Store Connect offers no feedback to the account.
    var latestFeedback: [BetaFeedbackModel]? = nil

    static let feedbackLimit = 5
}

@MainActor
protocol TestFlightSummaryFetching {
    func summary(appId: String, account: AccountModel) async throws -> TestFlightSummary
}

/// The latest builds, the beta groups and each group's tester count.
@MainActor
struct TestFlightSummaryService: TestFlightSummaryFetching {

    let keychain: KeyStorable

    func summary(appId: String, account: AccountModel) async throws -> TestFlightSummary {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw ServiceSnapshotError.noCredentials
        }
        let connection = AppleAccountConnection(credentials: credentials)
        async let buildsResult = connection.fetchBuilds(appId: appId, limit: 5)
        async let groupsResult = connection.fetchBetaGroups(appId: appId)
        // Feedback is a bonus: a failure (or an account without the
        // capability) leaves it out, never the summary. Both kinds are
        // asked at once.
        async let crashesResult = try? connection.fetchBetaFeedback(kind: .crash, appId: appId, limit: TestFlightSummary.feedbackLimit)
        async let screenshotsResult = try? connection.fetchBetaFeedback(kind: .screenshot, appId: appId, limit: TestFlightSummary.feedbackLimit)
        let builds = try await buildsResult
        let groups = try await groupsResult
        let crashes = await crashesResult
        let screenshots = await screenshotsResult
        let feedback = Self.mergedFeedback(crashes: crashes, screenshots: screenshots)
        let testers = await Self.testerCount(groups: groups) { try? await connection.fetchTesterCount(groupId: $0) }
        return TestFlightSummary(
            latestBuild: builds.max { ($0.uploadedDate ?? .distantPast) < ($1.uploadedDate ?? .distantPast) },
            groupCount: groups.count,
            externalGroupCount: groups.filter { !$0.isInternalGroup }.count,
            testerCount: testers,
            latestFeedback: feedback
        )
    }

    /// Tester counts asked at once.
    static let testerCountConcurrency = 4

    /// Crashes and screenshots, newest first; `nil` when both requests
    /// failed. Pure, internal for tests.
    static func mergedFeedback(crashes: [BetaFeedbackModel]?, screenshots: [BetaFeedbackModel]?) -> [BetaFeedbackModel]? {
        guard crashes != nil || screenshots != nil else { return nil }
        return ((crashes ?? []) + (screenshots ?? [])).sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
    }

    /// The testers of every group: a group's own count, else `fetch` (at
    /// most `testerCountConcurrency` at once); `nil` when none is known.
    /// Internal for tests.
    static func testerCount(groups: [BetaGroupModel],
                            fetch: @escaping @Sendable (String) async -> Int?) async -> Int? {
        let known = groups.compactMap(\.testerCount)
        var testers: Int? = known.isEmpty ? nil : known.reduce(0, +)
        var missing = groups.filter { $0.testerCount == nil }.map(\.id)[...]
        await withTaskGroup(of: Int?.self) { group in
            for _ in 0..<testerCountConcurrency {
                guard let id = missing.popFirst() else { break }
                group.addTask { await fetch(id) }
            }
            while let count = await group.next() {
                if let count { testers = (testers ?? 0) + count }
                if let id = missing.popFirst() {
                    group.addTask { await fetch(id) }
                }
            }
        }
        return testers
    }
}

extension TestFlightSummary {
    /// "2 beta groups · 24 testers" (the delivery tracker).
    var groupsText: String {
        let groups = String(localized: "\(groupCount) beta groups", comment: "TestFlight widget: how many beta groups the app has.")
        guard let testers = testerCount else { return groups }
        let testerText = String(localized: "\(testers) testers", comment: "TestFlight widget: testers summed over the beta groups.")
        return "\(groups) · \(testerText)"
    }
}

// MARK: - Remote Config

/// One Firebase project's Remote Config template, in short.
struct RemoteConfigSummary: Codable, Hashable, Sendable {
    var versionNumber: String?
    var updateTime: Date?
    /// Who published it (e-mail or name), when Google says.
    var updatedBy: String?
    /// Top-level parameters plus the parameters of every group.
    var parameterCount: Int
    var conditionCount: Int

    init(template: RemoteConfigTemplate) {
        versionNumber = template.version?.versionNumber
        updateTime = template.version?.updateTime.flatMap(AppleAccountConnection.parseISO8601Date)
        updatedBy = template.version?.updateUser?.email ?? template.version?.updateUser?.name
        parameterCount = (template.parameters?.count ?? 0)
            + (template.parameterGroups?.values.reduce(0) { $0 + ($1.parameters?.count ?? 0) } ?? 0)
        conditionCount = template.conditions?.count ?? 0
    }

    init(versionNumber: String?, updateTime: Date?, updatedBy: String?, parameterCount: Int, conditionCount: Int) {
        self.versionNumber = versionNumber
        self.updateTime = updateTime
        self.updatedBy = updatedBy
        self.parameterCount = parameterCount
        self.conditionCount = conditionCount
    }
}

@MainActor
protocol RemoteConfigSummaryFetching {
    func summary(projectId: String, account: AccountModel) async throws -> RemoteConfigSummary
}

/// `GET` the template (`RemoteConfigTemplateService`), the same read as the
/// Remote Config screen. A Google sign-in without Remote Config's scope is
/// never asked (the screen asks for the access).
@MainActor
struct RemoteConfigSummaryService: RemoteConfigSummaryFetching {

    let keychain: KeyStorable
    var googleAuth: (any GoogleAuthServicing)?

    func summary(projectId: String, account: AccountModel) async throws -> RemoteConfigSummary {
        guard let provider = try provider(for: account) else { throw ServiceSnapshotError.noCredentials }
        let (template, _) = try await RemoteConfigTemplateService.fetch(provider: provider, projectId: projectId)
        return RemoteConfigSummary(template: template)
    }

    /// The account's Firebase provider. Throws `needsGoogleAccess` for a Google sign-in
    /// without Remote Config's scope.
    func provider(for account: AccountModel) throws -> APIProviderFirebase? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)") else { return nil }
        let auth: any GoogleAuthServicing = googleAuth ?? GoogleAuthService.shared
        if let loginId = GoogleLoginReferences.loginId(of: account, keychain: keychain),
           !auth.hasGranted([GoogleSensitiveScopeFeature.remoteConfig.scope], for: loginId) {
            throw ServiceSnapshotError.needsGoogleAccess
        }
        return BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: auth)
    }
}
