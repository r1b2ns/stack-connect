import Foundation

// MARK: - Row

/// One row of a Phase D list widget (Release radar, Beta feedback…): built
/// from stored data by the kind's reader, never stored itself. Semantic
/// data only: the Today module turns it into text, icons and colours.
struct NowWidgetRow: Identifiable, Hashable {
    /// Stable across loads.
    let id: String
    /// When the thing happened (sorting); `nil` when the source has no date.
    let date: Date?
    /// The account the row comes from (the widget groups its rows by account
    /// when they come from more than one); `nil` when it has none (Project
    /// spotlight).
    let accountId: String?
    let content: NowWidgetRowContent
    /// Every row opens a screen (plan `now-tab.md` §4.2).
    var destination: TodayDestination
}

/// What a row says.
enum NowWidgetRowContent: Hashable {
    /// A store version and where it stands (Release radar).
    case release(NowReleaseRadarItem)
    /// A TestFlight tester's feedback (Beta feedback).
    case betaFeedback(NowBetaFeedbackItem)
    /// One line of a project's spotlight (Project spotlight).
    case projectFact(NowProjectFact)
    /// One repository's recent runs (CI/CD health).
    case pipelineHealth(NowPipelineHealthItem)
    /// One open pull / merge request (Pull requests).
    case pullRequest(NowPullRequestItem)
    /// A certificate or provisioning profile that expires soon (Expirations).
    case expiration(NowExpirationItem)
    /// One CI run counted by Numbers' Pipelines (its runs list).
    case pipelineRun(NowPipelineRunItem)
}

// MARK: - Pipeline runs

/// One CI run of a watched repository (the runs Numbers' Pipelines counts).
struct NowPipelineRunItem: Hashable {
    let run: CodePipelineRun
    let repository: CodeRepository
    /// When it started (its snapshot's fetch when the host gave no start).
    let date: Date
}

// MARK: - Expirations

/// An App Store Connect certificate or provisioning profile near its expiry
/// (or past it).
struct NowExpirationItem: Hashable {

    enum Asset: Hashable {
        /// With how many profiles depend on it.
        case certificate(CertificateModel, dependentProfiles: Int)
        case profile(ProvisioningProfileModel)
    }

    let asset: Asset
    let expiresAt: Date
    /// Whole days until the expiry day; negative once expired.
    let daysLeft: Int
    let isExpired: Bool

    /// Expired, or 7 days or less left.
    var isUrgent: Bool { isExpired || daysLeft <= CertificatesTodayProvider.urgentDays }
}

// MARK: - Pull requests

/// One open pull / merge request and what it asks of the token owner.
struct NowPullRequestItem: Hashable {

    enum Role: Hashable {
        /// The token owner is asked to review it.
        case reviewRequested
        /// The token owner opened it.
        case mine
        case other
    }

    let pull: CodePullRequest
    let repository: CodeRepository
    let role: Role
}

// MARK: - CI/CD health

/// One repository's recent CI runs.
struct NowPipelineHealthItem: Hashable {
    let repository: CodeRepository
    /// The branch of the strip (the default one); `nil` when the strip mixes
    /// every branch (the default one had no run).
    let branch: String?
    /// The latest completed runs, oldest first.
    let strip: [CodePipelineStatus]
    /// The latest run's status, a live one included.
    let latest: CodePipelineStatus
    let latestDate: Date

    /// The share of the strip that passed (failed and passed runs only);
    /// `nil` without either.
    var passRate: Double? {
        let passed = strip.filter { $0 == .succeeded }.count
        let failed = strip.filter { $0 == .failed }.count
        guard passed + failed > 0 else { return nil }
        return Double(passed) / Double(passed + failed)
    }
}

// MARK: - Project spotlight

/// One project's spotlight: its rows (current version, CI/CD, reviews).
struct NowProjectSpotlight: Identifiable, Hashable {
    let id: UUID
    /// Empty for a pinned project that is gone.
    let name: String
    let rows: [NowWidgetRow]

    var widgetTarget: NowWidgetTarget { .project(id: id) }
}

/// What one line of Project spotlight says.
enum NowProjectFact: Hashable {
    /// The project's apps' versions on the move (Release radar's items).
    case version(releases: [NowReleaseRadarItem])
    /// The project's repositories: runs live now, and the latest run of
    /// each workflow of the last 24 hours by outcome.
    case pipelines(running: Int, failed: Int, passed: Int, repositories: Int)
    /// The synced reviews of the project's apps.
    case reviews(average: Double?, count: Int, unreplied: Int)
}

// MARK: - Beta feedback

/// One TestFlight feedback (a crash or a screenshot) of one app.
struct NowBetaFeedbackItem: Hashable {
    let feedback: BetaFeedbackModel
    let appName: String
    let iconUrl: String?
    let platform: DashboardPlatform?
}

// MARK: - Release radar

/// One version of one app in one store, and the stage it is at.
struct NowReleaseRadarItem: Hashable {

    enum Stage: Hashable {
        /// Submitted, not yet picked up by the store's review.
        case waitingForReview
        /// Under the store's review.
        case inReview
        /// Refused by the store's review.
        case rejected
        /// Approved, waiting for the developer (or a phased release).
        case awaitingRelease
        /// A Google Play staged rollout in progress or halted.
        case rollout
        /// Live on a Google Play track.
        case published
    }

    /// The same row the Home's In Review / Awaiting Release widgets draw
    /// (name, icon, platform, status text and progress), or one built the
    /// same way for a published Google Play release.
    let entry: DashboardEntry
    let stage: Stage
}

// MARK: - Ratings

/// The synced customer reviews of both stores in short: their average
/// rating, how many there are and how they spread over 1 to 5 stars. The
/// stores' full rating counts (ratings without a review) are not stored, so
/// the widget says "reviews", not "ratings".
struct NowRatingsSummary: Hashable {
    /// Reviews per star, `counts[0]` for 1 star … `counts[4]` for 5 stars.
    let counts: [Int]

    /// Reviews rated 1 to 5 stars; others are left out.
    init(ratings: [Int]) {
        var counts = Array(repeating: 0, count: 5)
        for rating in ratings where (1...5).contains(rating) {
            counts[rating - 1] += 1
        }
        self.counts = counts
    }

    var count: Int { counts.reduce(0, +) }

    /// `nil` without a review.
    var average: Double? {
        guard count > 0 else { return nil }
        let sum = counts.enumerated().reduce(0) { $0 + ($1.offset + 1) * $1.element }
        return Double(sum) / Double(count)
    }

    /// The share of the reviews with `stars` (1…5).
    func share(of stars: Int) -> Double {
        guard count > 0, (1...5).contains(stars) else { return 0 }
        return Double(counts[stars - 1]) / Double(count)
    }
}

// MARK: - Firebase project

/// One Firebase project of a stored account, with the numbers the app last
/// fetched for it (the Firebase Analytics widgets' snapshot). The Growth
/// widgets pin one (Realtime, Stability, Remote Config).
struct NowFirebaseProject: Identifiable, Hashable {
    let target: HomeWidgetFirebaseTarget
    /// `nil` until the app fetched the project's numbers once.
    var metrics: FirebaseAnalyticsWidgetMetrics?
    /// Crash-free users per app version (last 7 days); `nil` until fetched.
    var versionStability: FirebaseVersionStability? = nil
    /// The Remote Config template in short (the Remote Config service
    /// snapshot); `nil` until fetched.
    var remoteConfig: RemoteConfigSummary? = nil

    var id: String { target.id }

    /// Versions with fewer users than this are left out of Stability's rows
    /// (a handful of users makes any rate look alarming).
    static let minimumVersionUsers = 50
    /// Stability's version rows.
    static let stabilityRowLimit = 3

    /// The versions that crash the most (lowest crash-free users first), at
    /// most `stabilityRowLimit`.
    var worstVersions: [FirebaseVersionStabilityRow] {
        let rows = (versionStability?.current ?? []).filter { $0.crashFreeRate != nil && $0.activeUsers >= Self.minimumVersionUsers }
        return Array(rows.sorted { lhs, rhs in
            if lhs.crashFreeRate != rhs.crashFreeRate { return (lhs.crashFreeRate ?? 1) < (rhs.crashFreeRate ?? 1) }
            if lhs.activeUsers != rhs.activeUsers { return lhs.activeUsers > rhs.activeUsers }
            return (lhs.platform, lhs.appVersion) < (rhs.platform, rhs.appVersion)
        }.prefix(Self.stabilityRowLimit))
    }
    var name: String { target.displayName }

    /// What the widget configuration stores.
    var widgetTarget: NowWidgetTarget { .firebaseProject(accountId: target.accountId, projectId: target.projectId) }
}

// MARK: - Body

/// What a widget on Now shows.
enum NowWidgetBody: Hashable {
    /// One of the five Today sections (Live, Needs attention, Numbers,
    /// Activity, New reviews).
    case section(TodayFeedSection)
    /// A list widget of Phase D: every row, in order. The widget shows the
    /// first `NowWidgetLayout.listItemLimit`, then "See all · N".
    case rows([NowWidgetRow])
    /// Realtime: the pinned project's users of the last 30 minutes.
    case realtime(NowFirebaseProject)
    /// Stability: the pinned project's crash-free users and its worst
    /// versions.
    case stability(NowFirebaseProject)
    /// Remote Config: the pinned project's active template version and its
    /// publish (no version history is stored, Q12).
    case remoteConfig(NowFirebaseProject)
    /// Project spotlight: the pinned project's rows.
    case project(NowProjectSpotlight)
    /// Ratings: the average of the synced reviews and their spread.
    case ratings(NowRatingsSummary)
    /// A widget of the layout that can't show anything now (Project
    /// spotlight with the projects feature off): shown only in edit mode,
    /// with its empty text, so it can still be moved or removed.
    case unavailable

    /// Nothing to show: the widget's empty text.
    var isEmpty: Bool {
        switch self {
        case .section(let section):  return section.cards.isEmpty
        case .rows(let rows):        return rows.isEmpty
        case .realtime(let project):  return project.metrics?.realtimeTotal == nil
        case .stability(let project): return project.metrics?.crashFreeRate == nil && project.worstVersions.isEmpty
        case .remoteConfig(let project): return project.remoteConfig == nil
        case .project(let spotlight): return spotlight.rows.isEmpty
        case .ratings(let summary): return summary.count == 0
        case .unavailable:          return true
        }
    }

    /// The "See all · N" count.
    var total: Int {
        switch self {
        case .section(let section): return section.total
        case .rows(let rows):       return rows.count
        case .realtime, .stability, .remoteConfig, .project, .ratings, .unavailable: return 0
        }
    }

    /// The pinned target's name, shown after the widget's title.
    var targetName: String? {
        switch self {
        case .realtime(let project), .stability(let project), .remoteConfig(let project): return project.name
        case .project(let spotlight):                                                     return spotlight.name.isEmpty ? nil : spotlight.name
        case .section, .rows, .ratings, .unavailable:                                     return nil
        }
    }

    /// Where a summary widget's title and number lead; `nil` for the list
    /// widgets (their full list, `NowWidgetTap.headerDestination`).
    var mainDestination: TodayDestination? {
        switch self {
        case .realtime(let project), .stability(let project): return .analytics(project.target)
        case .remoteConfig(let project):                      return .remoteConfig(project.target)
        case .project(let spotlight):                         return .project(id: spotlight.id)
        case .ratings:                                        return .allReviews
        case .section, .rows, .unavailable:                   return nil
        }
    }

    /// The Today section, for the five current kinds.
    var section: TodayFeedSection? {
        if case .section(let section) = self { return section }
        return nil
    }

    /// The rows, for the Phase D list kinds and Project spotlight.
    var rows: [NowWidgetRow] {
        switch self {
        case .rows(let rows):         return rows
        case .project(let spotlight): return spotlight.rows
        default:                      return []
        }
    }
}

// MARK: - Data

/// What the Phase D widgets read, for every kind at once (Now shows some,
/// the Widgets gallery previews them all). Built from stored data only.
struct NowWidgetData: Hashable {
    /// Release radar's rows, in order.
    var releaseRadar: [NowWidgetRow] = []
    /// Beta feedback's rows, newest first.
    var betaFeedback: [NowWidgetRow] = []
    /// CI/CD health's rows: failing repositories first.
    var pipelinesHealth: [NowWidgetRow] = []
    /// Pull requests' rows: newest first.
    var pullRequests: [NowWidgetRow] = []
    /// Expirations' rows: soonest first.
    var expirations: [NowWidgetRow] = []
    /// The runs Numbers' Pipelines counts, newest first (its list; read
    /// with the code hosts).
    var pipelineRuns: [NowWidgetRow] = []
    /// Ratings: the synced reviews of both stores in short.
    var ratings = NowRatingsSummary(ratings: [])
    /// The account types the user has connected (the gallery's "Connect …"
    /// entries, Q5).
    var connectedProviders: Set<ProviderType> = []
    /// The Firebase projects the Growth widgets can pin, by name.
    var firebaseProjects: [NowFirebaseProject] = []
    /// Every project's spotlight, in the projects list's order; empty with
    /// the projects feature off.
    var projects: [NowProjectSpotlight] = []
    /// The projects feature is on (flag `projects`): Project spotlight is
    /// offered (with at least one project) and shown.
    var projectsEnabled = false

    /// Project spotlight is offered in the gallery: the feature is on and
    /// the user has a project.
    var offersProjectSpotlight: Bool { projectsEnabled && !projects.isEmpty }

    static let empty = NowWidgetData()

    /// The body of a Phase D kind's widget; `nil` for the Today sections. A
    /// Growth widget shows its pinned project (without numbers when the
    /// project is gone); unpinned (the gallery's preview), the first project
    /// with something to show.
    func body(for configuration: NowWidgetConfiguration) -> NowWidgetBody? {
        switch configuration.kind {
        case .releaseRadar: return .rows(releaseRadar)
        case .betaFeedback: return .rows(betaFeedback)
        case .pipelinesHealth: return .rows(pipelinesHealth)
        case .pullRequests: return .rows(pullRequests)
        case .expirations: return .rows(expirations)
        case .ratings:     return .ratings(ratings)
        case .realtime:
            return project(for: configuration.target) { $0.metrics?.realtimeTotal != nil }.map(NowWidgetBody.realtime)
        case .stability:
            return project(for: configuration.target) { !NowWidgetBody.stability($0).isEmpty }.map(NowWidgetBody.stability)
        case .remoteConfig:
            return project(for: configuration.target) { $0.remoteConfig != nil }.map(NowWidgetBody.remoteConfig)
        case .projectSpotlight:
            return spotlight(for: configuration.target).map(NowWidgetBody.project)
        default:            return nil
        }
    }

    /// The pinned Firebase project, or for no target the first one `hasData`.
    private func project(for target: NowWidgetTarget?, hasData: (NowFirebaseProject) -> Bool) -> NowFirebaseProject? {
        guard let target else { return firebaseProjects.first(where: hasData) }
        guard case .firebaseProject(let accountId, let projectId) = target else { return nil }
        return firebaseProjects.first { $0.target.accountId == accountId && $0.target.projectId == projectId }
            ?? NowFirebaseProject(target: HomeWidgetFirebaseTarget(accountId: accountId, projectId: projectId, displayName: projectId))
    }

    /// The pinned project (an empty one when it is gone), or for no target
    /// the first one; `nil` with the projects feature off.
    private func spotlight(for target: NowWidgetTarget?) -> NowProjectSpotlight? {
        guard projectsEnabled else { return nil }
        guard let target else { return projects.first }
        guard case .project(let id) = target else { return nil }
        return projects.first { $0.id == id } ?? NowProjectSpotlight(id: id, name: "", rows: [])
    }

    /// What a target-pinning kind can pin: the Firebase projects for the
    /// Growth kinds, the projects for Project spotlight.
    func targets(for kind: NowWidgetKind) -> [NowWidgetTargetOption] {
        switch kind {
        case .realtime, .stability, .remoteConfig:
            return firebaseProjects.map { NowWidgetTargetOption(target: $0.widgetTarget, name: $0.name, detail: $0.target.accountName) }
        case .projectSpotlight:
            return projectsEnabled ? projects.map { NowWidgetTargetOption(target: $0.widgetTarget, name: $0.name, detail: nil) } : []
        default:
            return []
        }
    }

    /// The rows of a Phase D list kind (the full list).
    func rows(of kind: NowWidgetKind) -> [NowWidgetRow] {
        switch kind {
        case .releaseRadar: return releaseRadar
        case .betaFeedback: return betaFeedback
        case .pipelinesHealth: return pipelinesHealth
        case .pullRequests: return pullRequests
        case .expirations: return expirations
        default:            return []
        }
    }
}

/// Reads `NowWidgetData` from storage (no network).
protocol NowWidgetDataReading: Sendable {
    /// Reads what `kinds` show; the other kinds' data stays empty (Now
    /// passes its layout's kinds, the gallery every kind, a full list its
    /// own kind).
    func read(context: TodayContext, kinds: Set<NowWidgetKind>) async -> NowWidgetData
}

extension NowWidgetDataReading {
    /// Every kind (the Widgets gallery's previews).
    func read(context: TodayContext) async -> NowWidgetData {
        await read(context: context, kinds: Set(NowWidgetKind.allCases))
    }
}

/// The live reader: the readers of the kinds asked, from `storage`. Runs off
/// the main actor (a nonisolated async function); the stored apps are read
/// once and shared by the readers that need them.
struct NowWidgetDataReader: NowWidgetDataReading {

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared
    /// The Firebase Analytics widgets' snapshot (a file in the App Group).
    var snapshot: @Sendable () -> FirebaseAnalyticsWidgetSnapshot? = { FirebaseAnalyticsWidgetSnapshotStore.load() }

    func read(context: TodayContext, kinds: Set<NowWidgetKind>) async -> NowWidgetData {
        var data = NowWidgetData()
        data.connectedProviders = Set(context.accounts.values.map(\.providerType))
        data.projectsEnabled = featureFlags.isEnabled(.projects)
        let needs = NowWidgetDataNeeds(kinds: kinds, projectsEnabled: data.projectsEnabled)
        let allApps: [AppModel]? = needs.apps ? ((try? await storage.fetchAll(AppModel.self)) ?? []) : nil
        if needs.releaseRadar {
            data.releaseRadar = await NowReleaseRadarReader(storage: storage).rows(context: context, allApps: allApps)
        }
        if needs.betaFeedback {
            data.betaFeedback = await NowBetaFeedbackReader(storage: storage).rows(context: context, allApps: allApps)
        }
        if needs.expirations {
            data.expirations = await NowExpirationsReader(storage: storage).rows(context: context)
        }
        if needs.firebaseProjects {
            data.firebaseProjects = await NowFirebaseProjectsReader(snapshot: snapshot).projects(context: context, storage: storage)
        }
        var codeHost = NowCodeHostData.empty
        if needs.codeHost {
            codeHost = await NowCodeHostData.load(storage: storage, context: context, featureFlags: featureFlags)
        }
        var reviews: [DashboardReview] = []
        if needs.reviews {
            reviews = await NowStoreReviewsReader.rows(storage: storage, context: context, sharedApps: allApps)
        }
        data.ratings = NowRatingsSummary(ratings: reviews.map(\.review.rating))
        data.pipelinesHealth = NowPipelinesHealthReader.rows(codeHost)
        data.pullRequests = NowPullRequestsReader.rows(codeHost)
        data.pipelineRuns = NowPipelineRunsReader.rows(codeHost, now: context.now)
        if needs.projects {
            data.projects = await NowProjectSpotlightReader(storage: storage, featureFlags: featureFlags)
                .spotlights(context: context, releaseRadar: data.releaseRadar, codeHost: codeHost, reviews: reviews, allApps: allApps)
        }
        return data
    }
}

/// What reading `kinds` takes: each source only when a kind asked shows it
/// (Project spotlight is built from Release radar, the code hosts and the
/// reviews). Pure, internal for tests.
struct NowWidgetDataNeeds: Equatable {
    let releaseRadar: Bool
    let betaFeedback: Bool
    let expirations: Bool
    let firebaseProjects: Bool
    let codeHost: Bool
    let reviews: Bool
    let projects: Bool

    init(kinds: Set<NowWidgetKind>, projectsEnabled: Bool) {
        projects = projectsEnabled && kinds.contains(.projectSpotlight)
        releaseRadar = kinds.contains(.releaseRadar) || projects
        betaFeedback = kinds.contains(.betaFeedback)
        expirations = kinds.contains(.expirations)
        firebaseProjects = !kinds.isDisjoint(with: [.realtime, .stability, .remoteConfig])
        codeHost = !kinds.isDisjoint(with: [.pipelinesHealth, .pullRequests]) || projects
        reviews = kinds.contains(.ratings) || projects
    }

    /// The stored apps are read (once) for these.
    var apps: Bool { releaseRadar || betaFeedback || reviews || projects }
}

// MARK: - Targets

/// One thing a target-pinning widget can pin, as the picker lists it.
struct NowWidgetTargetOption: Identifiable, Hashable {
    let target: NowWidgetTarget
    let name: String
    /// The account's name, to tell two accounts' projects apart.
    let detail: String?

    var id: NowWidgetTarget { target }
}

/// The Firebase projects of the stored Firebase accounts, as the Firebase
/// Analytics widgets' snapshot lists them, with their last numbers. Pure
/// over the snapshot; no network.
struct NowFirebaseProjectsReader {

    let snapshot: @Sendable () -> FirebaseAnalyticsWidgetSnapshot?

    /// `projects(context:)` with each project's Remote Config summary
    /// (`servicesnapshot.remoteconfig.*`, `TodayServiceSnapshotRefresher`).
    func projects(context: TodayContext, storage: PersistentStorable) async -> [NowFirebaseProject] {
        var projects = projects(context: context)
        let cache = ServiceSnapshotCache<RemoteConfigSummary>(storage: storage)
        for index in projects.indices {
            let target = projects[index].target
            projects[index].remoteConfig = await cache.load(
                key: ServiceSnapshotKey.remoteConfig(accountId: target.accountId, projectId: target.projectId)
            )?.value
        }
        return projects
    }

    func projects(context: TodayContext) -> [NowFirebaseProject] {
        guard context.accounts.values.contains(where: { $0.providerType == .firebase }),
              let snapshot = snapshot() else { return [] }
        return snapshot.projects
            .filter { context.accounts[$0.accountId]?.providerType == .firebase }
            .map { NowFirebaseProject(target: HomeWidgetFirebaseTarget($0), metrics: $0.metrics, versionStability: $0.versionStability) }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            }
    }
}
