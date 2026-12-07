import Foundation
import APIProviderFirebase
@testable import StackConnect

// MARK: - Mock adapter

/// A Growth adapter answering from closures, recording what it was asked.
final class MockGrowthAdapter: GrowthServiceAdapter, GrowthProjectsAdapting, GrowthFlagsAdapting, GrowthMetricsAdapting, @unchecked Sendable {

    let provider: ProviderType = .firebase
    var traits = GrowthFlagsTraits.firebase

    private let lock = NSLock()
    private var _projectsResult: Result<[GrowthProject], Error> = .success([])
    private var _documents: [String: Result<GrowthFlagsDocument, Error>] = [:]
    private var _publishResult: Result<GrowthFlagsDocument, Error>?
    private var _metrics: [String: Result<[MetricSeries], Error>] = [:]
    private var _calls: [String] = []
    private var _published: [GrowthFlagsDocument] = []

    var projectsResult: Result<[GrowthProject], Error> {
        get { lock.withLock { _projectsResult } }
        set { lock.withLock { _projectsResult = newValue } }
    }
    /// Keyed by `GrowthProject.id`.
    var documents: [String: Result<GrowthFlagsDocument, Error>] {
        get { lock.withLock { _documents } }
        set { lock.withLock { _documents = newValue } }
    }
    /// `nil`: the published document comes back with a new token.
    var publishResult: Result<GrowthFlagsDocument, Error>? {
        get { lock.withLock { _publishResult } }
        set { lock.withLock { _publishResult = newValue } }
    }
    var metricsResults: [String: Result<[MetricSeries], Error>] {
        get { lock.withLock { _metrics } }
        set { lock.withLock { _metrics = newValue } }
    }
    var calls: [String] { lock.withLock { _calls } }
    var published: [GrowthFlagsDocument] { lock.withLock { _published } }

    var projects: any GrowthProjectsAdapting { self }
    var flags: (any GrowthFlagsAdapting)? { self }
    var metrics: (any GrowthMetricsAdapting)? { self }

    private func record(_ call: String) {
        lock.withLock { _calls.append(call) }
    }

    func fetchProjects() async throws -> [GrowthProject] {
        record("projects")
        return try projectsResult.get()
    }

    func fetchDocument(for project: GrowthProject) async throws -> GrowthFlagsDocument {
        record("flags:\(project.origin.externalId)")
        guard let result = documents[project.id] else { throw URLError(.badServerResponse) }
        return try result.get()
    }

    func publish(_ document: GrowthFlagsDocument) async throws -> GrowthFlagsDocument {
        record("publish:\(document.projectExternalId)")
        lock.withLock { _published.append(document) }
        if let publishResult { return try publishResult.get() }
        var saved = document
        saved.revision?.token = "etag-published"
        return saved
    }

    func fetchMetrics(for project: GrowthProject, days: Int) async throws -> [MetricSeries] {
        record("metrics:\(project.origin.externalId)")
        guard let result = metricsResults[project.id] else { return [] }
        return try result.get()
    }
}

/// Hands out one adapter (or none: missing credentials).
@MainActor
struct MockGrowthAdapterFactory: GrowthAdapterMaking {
    let adapter: MockGrowthAdapter?

    func makeAdapter(for account: AccountModel) -> (any GrowthServiceAdapter)? {
        adapter
    }
}

// MARK: - Fixtures

enum GrowthFixtures {

    static let accountId = "acc"

    static func account(id: String = accountId, projects: [String]? = nil) -> AccountModel {
        var account = AccountModel(id: id, name: "Firebase", providerType: .firebase)
        account.appsBundles = projects
        return account
    }

    static func project(_ externalId: String = "demo", accountId: String = accountId, name: String? = nil) -> GrowthProject {
        GrowthProject(
            origin: RecordOrigin(accountId: accountId, provider: .firebase, externalId: externalId),
            name: name ?? externalId.capitalized,
            apps: [GrowthApp(externalId: "1:1:ios:\(externalId)", name: "\(externalId) iOS", platform: .ios, identifier: "com.example.\(externalId)")],
            region: nil,
            details: .firebase(projectNumber: "1", state: "ACTIVE", hostingSite: nil, storageBucket: "\(externalId).appspot.com", realtimeDatabaseInstance: nil, locationId: "us-central")
        )
    }

    static func revision(_ token: String = "etag-1") -> GrowthFlagsRevision {
        GrowthFlagsRevision(token: token, version: "7", updatedBy: "dev@example.com", updatedAt: nil, details: .firebase(parameterGroups: []))
    }

    /// A document with two audiences (`ios`, `beta`) and two flags: `banner`
    /// with a value for `beta`, `limit` with none.
    static func document(project: GrowthProject = project(), revision: GrowthFlagsRevision? = revision()) -> GrowthFlagsDocument {
        let skeleton = GrowthFlagsDocument(project: project, flags: [], audiences: [], revision: nil)
        let ios = Audience(origin: skeleton.audienceOrigin(name: "ios"), projectId: project.id, name: "ios",
                           summary: "device.os == 'ios'", size: nil, details: .firebase(expression: "device.os == 'ios'", tagColor: "BLUE"),
                           description: nil, evaluationOrder: 0)
        let beta = Audience(origin: skeleton.audienceOrigin(name: "beta"), projectId: project.id, name: "beta",
                            summary: "percent <= 10", size: nil, details: .firebase(expression: "percent <= 10", tagColor: "GREEN"),
                            description: "Beta users", evaluationOrder: 1)
        let banner = GrowthFlag(origin: skeleton.flagOrigin(key: "banner"), projectId: project.id, key: "banner", description: "Shows the banner",
                                valueType: .bool, defaultValue: .bool(false),
                                variants: [FlagVariant(key: "beta", name: nil, value: .bool(true))],
                                rules: [FlagRule(audienceId: beta.id, variantKey: "beta", rolloutFraction: nil)],
                                isEnabled: true, kind: .flag, updatedAt: nil,
                                details: .firebase(parameterGroup: nil, usesInAppDefault: false, templateVersion: "7"))
        let limit = GrowthFlag(origin: skeleton.flagOrigin(key: "limit"), projectId: project.id, key: "limit", description: nil,
                               valueType: .number, defaultValue: .number(5), variants: [], rules: [],
                               isEnabled: true, kind: .flag, updatedAt: nil,
                               details: .firebase(parameterGroup: "Limits", usesInAppDefault: false, templateVersion: "7"))
        return GrowthFlagsDocument(project: project, flags: [limit, banner], audiences: [beta, ios], revision: revision)
    }

    static func series(project: GrowthProject = project(), interval: MetricInterval = .day, values: [Double] = [10, 12]) -> MetricSeries {
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        return MetricSeries(
            origin: RecordOrigin(accountId: project.origin.accountId, provider: .firebase, externalId: "\(project.origin.externalId).activeUsers.\(interval.rawValue)"),
            projectId: project.id,
            metric: .activeUsers,
            interval: interval,
            range: DateInterval(start: start, duration: 86_400 * Double(values.count)),
            points: values.enumerated().map { MetricPoint(date: start.addingTimeInterval(86_400 * Double($0)), value: $1) },
            details: .firebase(propertyId: "123")
        )
    }
}

extension FeatureFlags {

    /// Flags on a fresh, private suite with `accountCategories` set as asked.
    static func testing(accountCategories: Bool) -> FeatureFlags {
        let suite = "FeatureFlagsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(accountCategories, forKey: FeatureFlag.accountCategories.rawValue)
        defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }
}
