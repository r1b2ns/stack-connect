import Foundation

/// The current release of a project across stores (plan `today.md` §5,
/// combined, phase 5), from the Current Release widget's data
/// (`ProjectWidgetDataLoader`, `CurrentReleaseSummary`): each platform's App
/// Store version state and Google Play production release, plus the latest
/// tag of the project's repositories.
///
/// | Card | Section |
/// |---|---|
/// | A project's release in motion on two or more platforms | Live |
///
/// **In motion:** at least one of the project's store apps has a release
/// Today shows as Live (in review, approved and waiting, a phased release or
/// a staged rollout; `TodayReleaseCards`). A project whose versions are all
/// live already (or only rejected) adds nothing, and so does a project with
/// a single platform (the version card says it all).
///
/// The card stands in for those Live release cards (`supersedes`), so the
/// same release never shows twice. Only while `projects` is ON (projects
/// are hidden otherwise); it opens the project.
@MainActor
struct CurrentReleaseTodayProvider: TodayCardProviding {

    enum Priority {
        /// Above an approved version waiting (70) and a version in review (60).
        static let currentRelease = 72
    }

    let storage: PersistentStorable
    var projects: (any ProjectStoring)?
    var featureFlags: FeatureFlags = .shared

    func cards(context: TodayContext) async -> [TodayCard] {
        guard featureFlags.isEnabled(.projects),
              context.accounts.values.contains(where: { $0.providerType.category == .stores }) else { return [] }
        let store = projects ?? ProjectStore.store(for: storage)
        let all = ((try? await store.projects()) ?? []).filter { project in
            project.links.contains { link in
                switch link.item {
                case .appStoreApp, .googlePlayApp: return true
                default:                           return false
                }
            }
        }
        guard !all.isEmpty else { return [] }
        let data = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: .everything)
        let phased = await HomeWidgetDataLoader.loadPhasedReleases(for: data.appStoreApps, storage: storage)
        let snapshots = all.contains(where: { !$0.repositoryLinks.isEmpty })
            ? ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? []) : []
        return all.compactMap { project in
            let scope = WidgetScope.project(ProjectScope(project: project))
            var scoped = data
            scoped.appStoreApps = scope.filterAppStoreApps(data.appStoreApps)
            scoped.googlePlay = scope.filterGooglePlaySources(data.googlePlay)
            return Self.card(project: project, data: scoped, phasedByVersionId: phased,
                             latestTag: Self.latestTag(of: project, in: snapshots))
        }
    }

    // MARK: Rules

    /// The card of one project, `nil` when nothing is in motion or it has a
    /// single platform. Internal for tests.
    static func card(
        project: ProjectModel,
        data: ProjectStoreData,
        phasedByVersionId: [String: PhasedReleaseModel],
        latestTag: String?
    ) -> TodayCard? {
        let moving = movingReleaseCards(data: data, phasedByVersionId: phasedByVersionId)
        guard !moving.isEmpty else { return nil }
        let summary = CurrentReleaseSummary.build(data)
        guard summary.rows.count >= 2 else { return nil }
        let progress = moving.lazy.compactMap { card -> DashboardProgress? in
            guard case .release(_, let entry) = card.content else { return nil }
            return entry.progress
        }.first
        let content = TodayCurrentRelease(
            projectId: project.id,
            projectName: project.name,
            latestVersion: summary.latestVersion,
            rows: summary.rows,
            progress: progress,
            tag: latestTag
        )
        let first = moving[0]
        return TodayCard(
            id: "today.currentrelease.\(project.id.uuidString).\(summary.latestVersion ?? "-")",
            section: .live,
            priority: Priority.currentRelease,
            date: moving.map(\.date).max() ?? .distantPast,
            source: first.source,
            dedupeKey: "currentrelease.\(project.id.uuidString)",
            content: .currentRelease(content),
            destination: .project(project.id),
            supersedes: Set(moving.compactMap(\.dedupeKey))
        )
    }

    /// The Live release cards of the scoped apps, as the store providers
    /// build them (a rejection needs attention: never superseded).
    static func movingReleaseCards(data: ProjectStoreData, phasedByVersionId: [String: PhasedReleaseModel]) -> [TodayCard] {
        let accounts = data.accounts
        let cards = TodayReleaseCards.inReviewCards(DashboardEntryBuilder.appStoreInReview(data.appStoreApps, accounts: accounts))
            + TodayReleaseCards.awaitingReleaseCards(DashboardEntryBuilder.appStoreAwaitingRelease(
                data.appStoreApps, phasedByVersionId: phasedByVersionId, accounts: accounts))
            + TodayReleaseCards.inReviewCards(DashboardEntryBuilder.googlePlayInReview(data.googlePlay))
            + TodayReleaseCards.awaitingReleaseCards(DashboardEntryBuilder.googlePlayAwaitingRelease(data.googlePlay))
        return TodayFeedBuilder.sorted(cards.filter { $0.section == .live })
    }

    /// The newest tag (by version) of the project's watched repositories.
    static func latestTag(of project: ProjectModel, in snapshots: [CodeHostRepositorySnapshot]) -> String? {
        let repositories = project.repositoryLinks
        guard !repositories.isEmpty else { return nil }
        let tags = snapshots.filter { snapshot in
            repositories.contains { $0.host == snapshot.repository.host
                && $0.path.caseInsensitiveCompare(snapshot.repository.fullPath) == .orderedSame }
        }.flatMap { $0.tags.map(\.name) }
        return ProjectVersionString.newest(tags)
    }
}

private extension ProjectModel {
    /// The repositories the project links (host and path).
    var repositoryLinks: [(host: CodeHostKind, path: String)] {
        links.compactMap { link in
            guard case let .repository(_, host, path) = link.item else { return nil }
            return (host, path)
        }
    }
}
