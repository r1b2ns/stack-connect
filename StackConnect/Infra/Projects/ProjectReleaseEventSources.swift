import Foundation
import APIProviderFirebase
import StackCore

// MARK: - Source protocol

/// Where the release timeline's events come from (plan `projects.md` §7):
/// one source per service. Phase 5 adds the code hosts (tags, commits,
/// merged pull requests) as another source, without touching the builder.
@MainActor
protocol ProjectReleaseEventSource {
    /// Names the source in logs.
    var name: String { get }
    /// Events from stored data only, shown at once.
    func storedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]
    /// Fresh events (network), replacing the stored ones; `nil` when nothing
    /// could be fetched (the stored events stay).
    func fetchedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]?
}

extension ProjectReleaseEventSource {
    func fetchedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]? { nil }
}

// MARK: - App Store

/// The App Store versions and builds of one app.
@MainActor
protocol AppStoreReleaseFetching {
    func versions(appId: String, account: AccountModel) async throws -> [AppStoreVersionModel]
    func builds(appId: String, account: AccountModel) async throws -> [BuildModel]
}

/// The version list's and TestFlight's calls (`AppleAccountConnection`).
@MainActor
struct LiveAppStoreReleaseFetcher: AppStoreReleaseFetching {
    let keychain: KeyStorable

    func versions(appId: String, account: AccountModel) async throws -> [AppStoreVersionModel] {
        try await connection(for: account).fetchAppStoreVersions(appId: appId, limit: 30)
    }

    func builds(appId: String, account: AccountModel) async throws -> [BuildModel] {
        try await connection(for: account).fetchBuilds(appId: appId, limit: 30)
    }

    private func connection(for account: AccountModel) throws -> AppleAccountConnection {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw ProjectWidgetServiceError.noCredentials
        }
        return AppleAccountConnection(credentials: credentials)
    }
}

/// App Store versions (state, created date), their phased releases and the
/// builds (upload, processing, TestFlight) of the project's App Store apps.
/// Stored: the cached versions (`version.<id>`) and each platform's latest
/// version (`AppModel.platformVersions`). Fetched: versions and builds, the
/// versions saved back to the cache.
@MainActor
struct AppStoreReleaseEventSource: ProjectReleaseEventSource {

    let storage: PersistentStorable
    let fetcher: any AppStoreReleaseFetching

    var name: String { "AppStore" }

    func storedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent] {
        let (apps, _) = await loadApps(in: scope)
        guard !apps.isEmpty else { return [] }
        let cached = ((try? await storage.fetchAll(AppStoreVersionModel.self)) ?? [])
        var events: [ProjectReleaseEvent] = []
        for app in apps {
            let versions = cached.filter { $0.appId == app.id }
            events += await versionEvents(versions, app: app)
            events += Self.latestStateEvents(app, covered: versions)
        }
        return events
    }

    func fetchedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]? {
        let (apps, accounts) = await loadApps(in: scope)
        guard !apps.isEmpty else { return nil }
        var events: [ProjectReleaseEvent] = []
        var fetchedAny = false
        let cached = ((try? await storage.fetchAll(AppStoreVersionModel.self)) ?? [])
        for app in apps {
            guard let account = accounts[app.accountId] else { continue }
            do {
                let versions = try await fetcher.versions(appId: app.id, account: account)
                fetchedAny = true
                for version in versions {
                    try? await storage.save(version, id: "version.\(version.id)")
                }
                events += await versionEvents(versions, app: app)
            } catch {
                Log.print.error("[ProjectReleases] App Store versions of \(app.id, privacy: .public) failed: \(error.localizedDescription)")
                let versions = cached.filter { $0.appId == app.id }
                events += await versionEvents(versions, app: app)
                events += Self.latestStateEvents(app, covered: versions)
            }
            do {
                let builds = try await fetcher.builds(appId: app.id, account: account)
                fetchedAny = true
                events += builds.map { Self.buildEvent($0, app: app) }
            } catch {
                Log.print.error("[ProjectReleases] Builds of \(app.id, privacy: .public) failed: \(error.localizedDescription)")
            }
        }
        return fetchedAny ? events : nil
    }

    // MARK: Events

    private func versionEvents(_ versions: [AppStoreVersionModel], app: AppModel) async -> [ProjectReleaseEvent] {
        var events = versions.map { Self.versionEvent($0, app: app) }
        for version in versions {
            if let phased = try? await storage.fetch(PhasedReleaseModel.self, id: "phased.\(version.id)"),
               let event = Self.phasedEvent(phased, version: version, app: app) {
                events.append(event)
            }
        }
        return events
    }

    static func versionEvent(_ version: AppStoreVersionModel, app: AppModel) -> ProjectReleaseEvent {
        let platform = DashboardPlatform(raw: version.platform?.rawValue)?.displayName
        return ProjectReleaseEvent(
            id: "asc.version.\(version.id)",
            badge: .appStore,
            version: version.versionString,
            title: version.appStoreState?.displayName ?? String(localized: "App Store version", comment: "Release timeline: an App Store version whose state is unknown."),
            detail: [app.name, platform].compactMap { $0 }.joined(separator: " · "),
            date: version.createdDate,
            dateKind: .created,
            statusColor: version.appStoreState.map { DashboardStatusColor($0.color) } ?? .gray,
            target: .appStoreVersion(version, accountId: app.accountId)
        )
    }

    static func phasedEvent(_ phased: PhasedReleaseModel, version: AppStoreVersionModel, app: AppModel) -> ProjectReleaseEvent? {
        guard let start = phased.startDate else { return nil }
        let title: String
        if let day = phased.displayDayNumber {
            title = String(localized: "Phased release · Day \(day) of 7", comment: "Release timeline: an App Store phased release in progress.")
        } else {
            title = String(localized: "Phased release", comment: "Release timeline: an App Store phased release (finished or not started).")
        }
        return ProjectReleaseEvent(
            id: "asc.phased.\(version.id)",
            badge: .appStore,
            version: version.versionString,
            title: title,
            detail: app.name,
            date: start,
            dateKind: .started,
            statusColor: phased.isPausedRollout ? .orange : .blue,
            target: .appStoreVersion(version, accountId: app.accountId)
        )
    }

    /// Each platform's latest version not in `covered`: its state, undated.
    static func latestStateEvents(_ app: AppModel, covered: [AppStoreVersionModel]) -> [ProjectReleaseEvent] {
        let coveredIds = Set(covered.map(\.id))
        let coveredVersions = Set(covered.map { "\($0.platform?.rawValue ?? "-").\($0.versionString ?? "-")" })
        return (app.platformVersions ?? []).compactMap { latest -> ProjectReleaseEvent? in
            guard let versionString = latest.versionString, let state = latest.appStoreState else { return nil }
            if let id = latest.id, coveredIds.contains(id) { return nil }
            let platform = DashboardPlatform(raw: latest.platform)
            if coveredVersions.contains("\(platform?.rawValue ?? latest.platform).\(versionString)") { return nil }
            let version = latest.id.map {
                AppStoreVersionModel(id: $0, platform: AppPlatform.from(latest.platform), appStoreState: state,
                                     versionString: versionString, appId: app.id)
            }
            return ProjectReleaseEvent(
                id: "asc.latest.\(app.accountId).\(app.id).\(latest.platform).\(versionString)",
                badge: .appStore,
                version: versionString,
                title: state.displayName,
                detail: [app.name, platform?.displayName].compactMap { $0 }.joined(separator: " · "),
                date: nil,
                dateKind: .created,
                statusColor: DashboardStatusColor(state.color),
                target: version.map { .appStoreVersion($0, accountId: app.accountId) }
            )
        }
    }

    static func buildEvent(_ build: BuildModel, app: AppModel) -> ProjectReleaseEvent {
        let number = build.version.map { String(localized: "Build \($0)", comment: "Release timeline: a build, with its build number.") }
            ?? String(localized: "Build", comment: "Release timeline: a build without a build number.")
        var detail = [app.name]
        if let platform = DashboardPlatform(raw: build.platform) { detail.append(platform.displayName) }
        if let external = build.externalBuildState, let text = Self.betaStateText(external) { detail.append(text) }
        return ProjectReleaseEvent(
            id: "asc.build.\(build.id)",
            badge: .testFlight,
            version: build.marketingVersion,
            title: "\(number) · \(build.processingStateLabel)",
            detail: detail.joined(separator: " · "),
            date: build.uploadedDate,
            dateKind: .uploaded,
            statusColor: build.processingStateColor,
            target: .build(build, appId: app.id, accountId: app.accountId)
        )
    }

    /// TestFlight external testing states worth a word on the timeline.
    static func betaStateText(_ state: String) -> String? {
        switch state {
        case "WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW":
            return String(localized: "In beta review", comment: "Release timeline: a build waiting for or in TestFlight beta review.")
        case "BETA_APPROVED", "IN_BETA_TESTING":
            return String(localized: "External testing", comment: "Release timeline: a build available to external TestFlight testers.")
        case "BETA_REJECTED":
            return String(localized: "Beta rejected", comment: "Release timeline: a build rejected by TestFlight beta review.")
        default:
            return nil
        }
    }

    private func loadApps(in scope: ProjectScope) async -> ([AppModel], [String: AccountModel]) {
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: .project(scope))
        return (data.appStoreApps, data.accounts)
    }
}

// MARK: - Google Play

/// Google Play releases per track with their state and rollout, from the
/// release summaries (refreshed by every sync) and the tracks cache. Google
/// Play's API lists no release dates: events are dated by when the caches
/// were read (`asOf`). Stored data only, never opens a Play edit.
@MainActor
struct GooglePlayReleaseEventSource: ProjectReleaseEventSource {

    let storage: PersistentStorable

    var name: String { "GooglePlay" }

    func storedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent] {
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: .project(scope))
        return data.googlePlay.flatMap(Self.events)
    }

    static func events(of source: GooglePlayDashboardSource) -> [ProjectReleaseEvent] {
        var events: [ProjectReleaseEvent] = []
        var seen = Set<GooglePlayReleaseKey>()
        let trackReleases = source.tracks?.tracks ?? []
        for summary in source.summaries?.summaries ?? [] {
            seen.insert(summary.releaseKey)
            let cached = trackReleases.first { $0.kind == summary.trackKind }?.releases
                .first { GooglePlayReleaseKey(track: summary.track, versionCodes: $0.versionCodes) == summary.releaseKey }
            let rollout = cached?.rolloutFraction
            let halted = cached?.status == .halted
            let state = rollout.map { ProjectReleaseStatusBuilder.rolloutText($0, halted: halted) } ?? summary.lifecycleState.displayName
            events.append(event(
                source,
                track: summary.track,
                name: summary.name,
                shortName: summary.shortName,
                codes: summary.releaseKey.versionCodes,
                state: state,
                color: rollout != nil ? (halted ? .orange : .blue) : DashboardStatusColor(summary.lifecycleState),
                date: source.summaries?.fetchedAt,
                release: cached
            ))
        }
        for track in trackReleases {
            for release in track.releases where !seen.contains(release.releaseKey(track: track.track)) {
                let rollout = release.rolloutFraction
                events.append(event(
                    source,
                    track: track.track,
                    name: release.name,
                    shortName: release.shortName,
                    codes: release.versionCodes.sorted(),
                    state: rollout.map { ProjectReleaseStatusBuilder.rolloutText($0, halted: release.status == .halted) } ?? release.status.displayName,
                    color: ProjectReleaseStatusBuilder.statusColor(of: release.status),
                    date: source.tracks?.fetchedAt,
                    release: release
                ))
            }
        }
        return events
    }

    // swiftlint:disable:next function_parameter_count
    private static func event(
        _ source: GooglePlayDashboardSource,
        track: String,
        name: String?,
        shortName: String,
        codes: [String],
        state: String,
        color: DashboardStatusColor,
        date: Date?,
        release: GooglePlayReleaseModel?
    ) -> ProjectReleaseEvent {
        let trackName = GooglePlayTrackKind(track: track).displayName
        let codesText = codes.isEmpty ? nil : "(\(codes.joined(separator: ", ")))"
        return ProjectReleaseEvent(
            id: "play.\(source.account.id).\(source.app.packageName).\(track).\(codes.joined(separator: "-"))",
            badge: .googlePlay,
            // A release without a name has only version codes: matched by time.
            version: name == nil ? nil : shortName,
            title: "\(trackName) · \(state)",
            detail: [source.app.displayName, codesText].compactMap { $0 }.joined(separator: " "),
            date: date,
            dateKind: .asOf,
            statusColor: color,
            target: .googlePlayRelease(app: source.app, accountId: source.account.id, track: track, release: release)
        )
    }
}

// MARK: - Firebase Remote Config

/// One published Remote Config template version.
struct RemoteConfigPublish: Hashable, Sendable {
    let versionNumber: String?
    let updateTime: Date?
    let updatedBy: String?
    let description: String?
}

@MainActor
protocol RemoteConfigVersionsFetching {
    func publishes(projectId: String, account: AccountModel) async throws -> [RemoteConfigPublish]
}

/// `remoteConfig:listVersions` (the Remote Config screen's API), the latest
/// 30 versions.
@MainActor
struct LiveRemoteConfigVersionsFetcher: RemoteConfigVersionsFetching {
    let keychain: KeyStorable

    func publishes(projectId: String, account: AccountModel) async throws -> [RemoteConfigPublish] {
        guard let provider = try RemoteConfigSummaryService(keychain: keychain).provider(for: account) else {
            throw ProjectWidgetServiceError.noCredentials
        }
        let response = try await provider.request(FirebaseAPI.v1.remoteConfig(projectId: projectId).listVersions(pageSize: 30))
        return (response.versions ?? []).map { version in
            RemoteConfigPublish(
                versionNumber: version.versionNumber,
                updateTime: version.updateTime.flatMap(AppleAccountConnection.parseISO8601Date),
                updatedBy: version.updateUser?.email ?? version.updateUser?.name,
                description: version.description
            )
        }
    }
}

/// Remote Config publishes of the project's Firebase projects, matched to a
/// version by time (one call per Firebase project, fetched only).
@MainActor
struct RemoteConfigReleaseEventSource: ProjectReleaseEventSource {

    let storage: PersistentStorable
    let fetcher: any RemoteConfigVersionsFetching
    /// Firebase project names by `HomeWidgetFirebaseTarget.id`.
    let projectNames: () -> [String: String]

    var name: String { "RemoteConfig" }

    func storedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent] { [] }

    func fetchedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]? {
        let targets = scope.firebaseTargets(knownNames: projectNames())
        guard !targets.isEmpty else { return nil }
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        var events: [ProjectReleaseEvent] = []
        var fetchedAny = false
        for target in targets {
            guard let account = accounts[target.accountId], account.providerType == .firebase else { continue }
            do {
                let publishes = try await fetcher.publishes(projectId: target.projectId, account: account)
                fetchedAny = true
                events += publishes.map { Self.event($0, target: target) }
            } catch {
                Log.print.error("[ProjectReleases] Remote Config versions of \(target.projectId, privacy: .public) failed: \(error.localizedDescription)")
            }
        }
        return fetchedAny ? events : nil
    }

    static func event(_ publish: RemoteConfigPublish, target: HomeWidgetFirebaseTarget) -> ProjectReleaseEvent {
        let title = publish.versionNumber.map {
            String(localized: "Remote Config published · v\($0)", comment: "Release timeline: a Remote Config template version was published, with its number.")
        } ?? String(localized: "Remote Config published", comment: "Release timeline: a Remote Config template was published.")
        let detail = [target.displayName, publish.description?.isEmpty == false ? publish.description : publish.updatedBy]
            .compactMap { $0 }
            .joined(separator: " · ")
        return ProjectReleaseEvent(
            id: "rc.\(target.accountId).\(target.projectId).\(publish.versionNumber ?? UUID().uuidString)",
            badge: .firebase,
            version: nil,
            title: title,
            detail: detail,
            date: publish.updateTime,
            dateKind: .published,
            statusColor: .orange,
            target: .remoteConfig(projectId: target.projectId, displayName: target.displayName, accountId: target.accountId)
        )
    }
}
