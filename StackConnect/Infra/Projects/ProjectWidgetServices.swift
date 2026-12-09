import Foundation
import APIProviderFirebase

// MARK: - Cache

/// A network-fed project widget's last answer for one item (an app, a
/// Firebase project), stored under `projectwidget.<key>` so the widget shows
/// it at once and only asks the service again when it is stale. Carries its
/// account id: `AccountCascadeDeleter` removes an account's entries.
struct ProjectWidgetCacheEntry: Codable, Sendable {
    let accountId: String
    let key: String
    var payload: Data
    var fetchedAt: Date

    static func storageId(key: String) -> String { "projectwidget.\(key)" }
}

/// Reads and writes `ProjectWidgetCacheEntry`s holding a `Value`. Failures
/// are logged and swallowed: a missing entry only means the widget waits
/// for the service.
struct ProjectWidgetCache<Value: Codable>: Sendable {

    let storage: PersistentStorable

    func load(key: String) async -> (value: Value, fetchedAt: Date)? {
        guard let entry = try? await storage.fetch(ProjectWidgetCacheEntry.self, id: ProjectWidgetCacheEntry.storageId(key: key)),
              let value = try? JSONDecoder().decode(Value.self, from: entry.payload) else {
            return nil
        }
        return (value, entry.fetchedAt)
    }

    func save(_ value: Value, key: String, accountId: String, at date: Date = Date()) async {
        do {
            let entry = ProjectWidgetCacheEntry(accountId: accountId, key: key, payload: try JSONEncoder().encode(value), fetchedAt: date)
            try await storage.save(entry, id: ProjectWidgetCacheEntry.storageId(key: key))
        } catch {
            Log.print.error("[Widget][Project] Cache save failed for \(key, privacy: .private(mask: .hash)): \(error.localizedDescription)")
        }
    }
}

// MARK: - Services

/// The network services of the project widgets that need one (plan
/// `projects.md` §5): App Store downloads, TestFlight, Remote Config and the
/// code hosts' CI.
@MainActor
struct ProjectWidgetServices {
    var downloads: any AppStoreDownloadsFetching
    var testFlight: any TestFlightSummaryFetching
    var remoteConfig: any RemoteConfigSummaryFetching
    var codeCI: any CodeCISummaryFetching

    static func live(keychain: KeyStorable = KeychainStorable.shared) -> ProjectWidgetServices {
        ProjectWidgetServices(
            downloads: AnalyticsReportsDownloadsService(keychain: keychain),
            testFlight: TestFlightSummaryService(keychain: keychain),
            remoteConfig: RemoteConfigSummaryService(keychain: keychain),
            codeCI: CodeCISummaryService(providers: LiveCodeHostProviderResolver(keychain: keychain))
        )
    }
}

enum ProjectWidgetServiceError: Error, Equatable {
    /// No stored credentials for the account.
    case noCredentials
    /// A Google sign-in that hasn't granted the scope the call needs.
    case needsGoogleAccess
}

// MARK: Downloads

/// Which App Store analytics report instance the Downloads widget sums.
enum ProjectDownloadsPeriod: String, CaseIterable, Codable, Hashable, Identifiable {
    /// The latest weekly report (7 days).
    case week
    /// The latest monthly report (a calendar month, about 30 days).
    case month

    var id: String { rawValue }

    var granularity: AnalyticsGranularity {
        switch self {
        case .week:  return .weekly
        case .month: return .monthly
        }
    }

    var title: String {
        switch self {
        case .week:  return String(localized: "7 days", comment: "Downloads widget: period picker, the latest weekly App Store report.")
        case .month: return String(localized: "30 days", comment: "Downloads widget: period picker, the latest monthly App Store report.")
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
    func downloads(appId: String, account: AccountModel, period: ProjectDownloadsPeriod) async throws -> AppStoreDownloadsResult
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

    func downloads(appId: String, account: AccountModel, period: ProjectDownloadsPeriod) async throws -> AppStoreDownloadsResult {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw ProjectWidgetServiceError.noCredentials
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

// MARK: TestFlight

/// One App Store app's TestFlight state.
struct TestFlightSummary: Codable, Hashable, Sendable {
    /// The most recently uploaded build.
    var latestBuild: BuildModel?
    var groupCount: Int
    var externalGroupCount: Int
    /// Testers summed over the groups (a tester in two groups counts twice);
    /// `nil` when no group's count could be read.
    var testerCount: Int?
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
            throw ProjectWidgetServiceError.noCredentials
        }
        let connection = AppleAccountConnection(credentials: credentials)
        async let buildsResult = connection.fetchBuilds(appId: appId, limit: 5)
        async let groupsResult = connection.fetchBetaGroups(appId: appId)
        let builds = try await buildsResult
        let groups = try await groupsResult
        var testers: Int?
        for group in groups {
            if let count = group.testerCount {
                testers = (testers ?? 0) + count
            } else if let count = try? await connection.fetchTesterCount(groupId: group.id) {
                testers = (testers ?? 0) + count
            }
        }
        return TestFlightSummary(
            latestBuild: builds.max { ($0.uploadedDate ?? .distantPast) < ($1.uploadedDate ?? .distantPast) },
            groupCount: groups.count,
            externalGroupCount: groups.filter { !$0.isInternalGroup }.count,
            testerCount: testers
        )
    }
}

// MARK: Remote Config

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
        guard let provider = try provider(for: account) else { throw ProjectWidgetServiceError.noCredentials }
        let (template, _) = try await RemoteConfigTemplateService.fetch(provider: provider, projectId: projectId)
        return RemoteConfigSummary(template: template)
    }

    /// The account's Firebase provider (shared with the timeline's Remote
    /// Config events). Throws `needsGoogleAccess` for a Google sign-in
    /// without Remote Config's scope.
    func provider(for account: AccountModel) throws -> APIProviderFirebase? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)") else { return nil }
        let auth: any GoogleAuthServicing = googleAuth ?? GoogleAuthService.shared
        if let loginId = GoogleLoginReferences.loginId(of: account, keychain: keychain),
           !auth.hasGranted([GoogleSensitiveScopeFeature.remoteConfig.scope], for: loginId) {
            throw ProjectWidgetServiceError.needsGoogleAccess
        }
        return BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: auth)
    }
}

// MARK: Code hosts

/// The `CodeHostProviding` of a stored code host account: its credentials
/// from the Keychain (`CodeHostCredentials`), never logged.
@MainActor
protocol CodeHostProviderResolving {
    /// `nil` when the account's credentials are gone.
    func provider(for account: AccountModel) -> (any CodeHostProviding)?
}

/// `BackendEnvironment.codeHostProviders` over the Keychain: the real hosts,
/// or the fake data mode's catalog.
@MainActor
struct LiveCodeHostProviderResolver: CodeHostProviderResolving {
    let keychain: KeyStorable
    var factory: (any CodeHostProviderMaking)?

    func provider(for account: AccountModel) -> (any CodeHostProviding)? {
        (factory ?? BackendEnvironment.codeHostProviders).makeProvider(for: account, keychain: keychain)
    }
}

/// One repository's CI at a glance.
struct CodeCISummary: Codable, Hashable, Sendable {
    /// The latest run on the default branch; `nil` when there is none (or
    /// the token can't read CI).
    var latestRun: CodePipelineRun?
    /// `nil` when the pull / merge requests couldn't be read.
    var openPullRequestCount: Int?
    /// `openPullRequestCount` is "at least" ("100+"): one page was read.
    var openPullRequestCountIsLowerBound: Bool? = nil
}

@MainActor
protocol CodeCISummaryFetching {
    func summary(of repository: CodeRepository, account: AccountModel) async throws -> CodeCISummary
}

/// The latest run on the default branch and the open pull / merge requests,
/// the repository detail screen's two calls, in parallel. Either may fail on
/// its own (a token without CI access still counts pull requests); both
/// failing throws the run's error.
@MainActor
struct CodeCISummaryService: CodeCISummaryFetching {

    let providers: any CodeHostProviderResolving

    func summary(of repository: CodeRepository, account: AccountModel) async throws -> CodeCISummary {
        guard let provider = providers.provider(for: account) else { throw ProjectWidgetServiceError.noCredentials }
        async let runResult = Self.capture { try await provider.latestPipelineRun(in: repository, branch: nil) }
        // The count only, from one page: never every pull request.
        async let pullsResult = Self.capture { try await provider.openPullRequestCount(in: repository) }
        let run = await runResult
        let pulls = await pullsResult
        switch (run, pulls) {
        case (.failure(let error), .failure):
            throw error
        default:
            let count = try? pulls.get()
            return CodeCISummary(latestRun: try? run.get(), openPullRequestCount: count?.count,
                                 openPullRequestCountIsLowerBound: count?.isLowerBound)
        }
    }

    private static func capture<Value: Sendable>(_ work: @Sendable () async throws -> Value) async -> Result<Value, Error> {
        do {
            return .success(try await work())
        } catch {
            return .failure(error)
        }
    }
}
