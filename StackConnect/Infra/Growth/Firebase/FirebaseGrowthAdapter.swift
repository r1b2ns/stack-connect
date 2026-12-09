import Foundation
import APIProviderFirebase
import StackProtocols

/// The Growth adapter of a Firebase account: projects and apps (Management
/// API), flags and audiences (Remote Config), metrics (Analytics Data API).
///
/// Holds one authenticated `APIProviderFirebase`. Service errors are thrown
/// unchanged, so the screens keep the existing Firebase error messages and
/// the Google sign-in recovery (`GoogleAccessRecovery`).
struct FirebaseGrowthAdapter: GrowthServiceAdapter {

    let provider: ProviderType = .firebase
    let projects: any GrowthProjectsAdapting
    let flags: (any GrowthFlagsAdapting)?
    let metrics: (any GrowthMetricsAdapting)?

    init(api: APIProviderFirebase, accountId: String) {
        projects = FirebaseGrowthProjects(api: api, accountId: accountId)
        flags = FirebaseGrowthFlags(api: api)
        metrics = FirebaseGrowthMetrics(api: api)
    }
}

// MARK: - Projects

struct FirebaseGrowthProjects: GrowthProjectsAdapting {

    let api: APIProviderFirebase
    let accountId: String

    func fetchProjects() async throws -> [GrowthProject] {
        var raw: [FirebaseProject] = []
        var pageToken: String?
        repeat {
            let response = try await api.request(FirebaseAPI.v1beta1.projects.get(pageSize: 100, pageToken: pageToken))
            raw.append(contentsOf: response.results ?? [])
            pageToken = response.nextPageToken
        } while pageToken != nil

        var projects: [GrowthProject] = []
        for project in raw {
            let apps = try await fetchApps(projectId: project.projectId ?? project.id)
            projects.append(FirebaseGrowthMapper.project(project, apps: apps, accountId: accountId))
        }
        Log.print.info("[Growth.Firebase] Loaded \(projects.count) project(s)")
        return projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The project's apps of the three platforms. One platform failing still
    /// returns the others (as the Firebase app list does), except when the
    /// Google sign-in expired or the API is disabled: every call fails then.
    private func fetchApps(projectId: String) async throws -> [GrowthApp] {
        let api = self.api
        async let ios = tolerant("iOS") {
            try await api.request(FirebaseAPI.v1beta1.projects.id(projectId).iosApps.get(pageSize: 100)).apps?.map(FirebaseGrowthMapper.app) ?? []
        }
        async let android = tolerant("Android") {
            try await api.request(FirebaseAPI.v1beta1.projects.id(projectId).androidApps.get(pageSize: 100)).apps?.map(FirebaseGrowthMapper.app) ?? []
        }
        async let web = tolerant("Web") {
            try await api.request(FirebaseAPI.v1beta1.projects.id(projectId).webApps.get(pageSize: 100)).apps?.map(FirebaseGrowthMapper.app) ?? []
        }
        return try await ios + android + web
    }

    private func tolerant(_ platform: String, _ fetch: @Sendable () async throws -> [GrowthApp]) async throws -> [GrowthApp] {
        do {
            return try await fetch()
        } catch {
            Log.print.error("[Growth.Firebase] Fetch \(platform, privacy: .public) apps failed: \(error.localizedDescription)")
            if FirebaseGrowthErrors.failsEveryCall(error) { throw error }
            return []
        }
    }
}

// MARK: - Flags (Remote Config)

struct FirebaseGrowthFlags: GrowthFlagsAdapting {

    let api: APIProviderFirebase
    let traits = GrowthFlagsTraits.firebase

    func fetchDocument(for project: GrowthProject) async throws -> GrowthFlagsDocument {
        let (template, etag) = try await RemoteConfigTemplateService.fetchRevision(provider: api, projectId: project.origin.externalId)
        if etag == nil {
            Log.print.error("[Growth.Firebase] No ETag for \(project.origin.externalId, privacy: .public): publishing needs a refresh")
        }
        // No ETag: an empty revision token, which `publish` refuses.
        let document = FirebaseGrowthMapper.document(template: template, etag: etag ?? "", project: project)
        Log.print.info("[Growth.Firebase] Loaded \(document.flags.count) flag(s), \(document.audiences.count) audience(s) for \(project.origin.externalId, privacy: .public)")
        return document
    }

    func publish(_ document: GrowthFlagsDocument) async throws -> GrowthFlagsDocument {
        // Never `If-Match: *`: that would overwrite a colleague's change.
        guard let revision = document.revision, !revision.token.isEmpty, revision.token != "*" else {
            throw GrowthAdapterError.missingRevision
        }
        let template = FirebaseGrowthMapper.template(from: document)
        let saved: RemoteConfigTemplate
        let etag: String?
        do {
            (saved, etag) = try await RemoteConfigTemplateService.publishRevision(
                template,
                etag: revision.token,
                provider: api,
                projectId: document.projectExternalId
            )
        } catch where RemoteConfigTemplateService.isConflict(error) {
            Log.print.error("[Growth.Firebase] Template of \(document.projectExternalId, privacy: .public) changed elsewhere")
            throw GrowthAdapterError.conflict
        }
        Log.print.info("[Growth.Firebase] Template published for \(document.projectExternalId, privacy: .public)")
        let project = GrowthProject(
            origin: RecordOrigin(accountId: document.accountId, provider: .firebase, externalId: document.projectExternalId),
            name: document.projectExternalId,
            apps: [],
            region: nil,
            details: nil
        )
        return FirebaseGrowthMapper.document(template: saved, etag: etag ?? "", project: project)
    }
}

// MARK: - Metrics (Analytics)

struct FirebaseGrowthMetrics: GrowthMetricsAdapting {

    let api: APIProviderFirebase

    func fetchMetrics(for project: GrowthProject, days: Int) async throws -> [MetricSeries] {
        let details = try await api.request(FirebaseAPI.v1beta1.projects.id(project.origin.externalId).analyticsDetails())
        guard let propertyId = details.analyticsProperty?.id, !propertyId.isEmpty else {
            throw GrowthAdapterError.noMetricsSource
        }
        let report = try await api.request(
            FirebaseAPI.analyticsData(propertyId: propertyId).runReport(
                RunReportRequest(
                    dimensions: [.init(name: "date")],
                    metrics: [
                        .init(name: "activeUsers"),
                        .init(name: "active7DayUsers"),
                        .init(name: "active28DayUsers")
                    ],
                    dateRanges: [.init(startDate: "\(days)daysAgo", endDate: "today")],
                    orderBys: [.init(dimension: .init(dimensionName: "date"), desc: false)],
                    keepEmptyRows: true
                )
            )
        )
        Log.print.info("[Growth.Firebase] Loaded metrics for \(project.origin.externalId, privacy: .public)")
        return FirebaseGrowthMapper.activeUsersSeries(report, project: project, propertyId: propertyId)
    }
}

// MARK: - Errors

enum FirebaseGrowthErrors {

    /// Errors after which every other call fails too: an expired Google
    /// sign-in, or an API disabled for the caller.
    static func failsEveryCall(_ error: Error) -> Bool {
        if let authError = error as? GoogleAuthError, authError.requiresSignIn { return true }
        if case .requestFailure(_, let response?, _)? = error as? APIProviderFirebase.Error, response.isServiceDisabled { return true }
        return false
    }
}

// MARK: - Factory

/// The live adapters: Firebase accounts get a `FirebaseGrowthAdapter` built
/// from their Keychain credentials (`BackendEnvironment.firebaseProviders`,
/// so fake data mode serves them in-process).
@MainActor
struct LiveGrowthAdapterFactory: GrowthAdapterMaking {

    var keychain: KeyStorable = KeychainStorable.shared
    var googleAuth: (any GoogleAuthServicing)?

    func makeAdapter(for account: AccountModel) -> (any GrowthServiceAdapter)? {
        switch account.providerType {
        case .firebase:
            guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)"),
                  let api = BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth ?? GoogleAuthService.shared)
            else { return nil }
            return FirebaseGrowthAdapter(api: api, accountId: account.id)
        case .apple, .googlePlay, .github, .gitlab, .azureDevOps:
            return nil
        }
    }
}
