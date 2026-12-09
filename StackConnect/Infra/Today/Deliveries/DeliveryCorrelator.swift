import Foundation

/// Links CI runs to the store builds they produced (plan `today.md` §7). A
/// pure function of stored data: same input, same deliveries.
///
/// 1. **Which runs:** runs of a repository linked to store apps
///    (`DeliveryLinkResolver`), on a branch matching `deploy/*` or
///    `release/*`, or a run (or a workflow on a branch) that was matched
///    before (`DeliveryMemory`). A `main` / `master` run of a repository
///    that delivered before is tried too, and becomes a delivery once a build
///    matches it. Cancelled and skipped runs never are.
/// 2. **Run ↔ store build:** a build of a linked app that reached the store
///    after the run started and before it finished plus `grace`
///    (TestFlight `uploadedDate`, the window a Google Play versionCode first
///    appeared in, App Distribution `createTime`).
/// 3. **Tie-break:** every linked app with a build in the window is its own
///    target of the run (white label); a build two overlapping runs could
///    claim goes to the run that started last (the newer commit). One build
///    per app and run: the latest.
/// 4. **States:** CI running → waiting for the store (until the grace
///    window ends; then the run is a plain finished run) → processing
///    (TestFlight) → ready. Failed when CI failed or TestFlight processing
///    failed (`FAILED` / `INVALID`); later stages are then not started.
enum DeliveryCorrelator {

    /// How long after a run ends its build may still appear.
    static let grace: TimeInterval = 30 * 60
    /// How far before a run's start a push on its branch counts as its push.
    static let pushWindow: TimeInterval = 3600
    /// Branch prefixes whose runs are deliveries.
    static let deliveryBranchPrefixes = ["deploy/", "release/"]
    /// Branches whose runs are tried once the repository delivered before.
    static let mainBranches: Set<String> = ["main", "master"]

    struct Input: Sendable {
        var repositories: [DeliveryRepositoryRuns]
        /// `CodeRepository.id` → the apps it delivers to.
        var links: [String: DeliveryLinkResolver.Link]
        /// `DeliveryApp.key` → its stored builds.
        var builds: [String: [DeliveryStoreBuild]]
        var memory: DeliveryMemory
        var now: Date
    }

    // MARK: - Deliveries

    static func deliveries(_ input: Input) -> [Delivery] {
        let candidates = candidates(input)
        let assignments = assign(builds: input.builds, to: candidates, now: input.now)
        var result: [Delivery] = []
        for candidate in candidates {
            let targets = (assignments[candidate.id] ?? [])
                .sorted { ($0.app.name, $0.app.key) < ($1.app.name, $1.app.key) }
            guard let delivery = delivery(for: candidate, targets: targets, now: input.now) else { continue }
            result.append(delivery)
        }
        return result.sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
    }

    // MARK: Candidates

    struct Candidate: Hashable {
        let id: String
        let accountId: String
        let repository: CodeRepository
        let run: CodePipelineRun
        let link: DeliveryLinkResolver.Link
        let start: Date
        /// Shown as a delivery before a build matched (a delivery branch, or
        /// remembered); otherwise only once matched.
        let showsBeforeMatch: Bool
        var pushedAt: Date?
    }

    static func isDeliveryBranch(_ branch: String?) -> Bool {
        guard let branch = branch?.lowercased() else { return false }
        return deliveryBranchPrefixes.contains { branch.hasPrefix($0) && branch.count > $0.count }
    }

    static func candidates(_ input: Input) -> [Candidate] {
        var result: [Candidate] = []
        var seen = Set<String>()
        for entry in input.repositories {
            guard let link = input.links[entry.repository.id], !link.apps.isEmpty else { continue }
            let repositoryId = entry.repository.id
            for run in entry.runs {
                guard let start = run.startedAt else { continue }
                if run.status == .cancelled || run.status == .skipped { continue }
                let remembered = input.memory.matchedRuns[DeliveryMemory.runKey(repositoryId: repositoryId, runId: run.id)] != nil
                    || input.memory.matchedWorkflowBranches[DeliveryMemory.workflowBranchKey(repositoryId: repositoryId, run: run)] != nil
                let onDeliveryBranch = isDeliveryBranch(run.branch)
                let onMainOfDeliveringRepository = run.branch.map { mainBranches.contains($0.lowercased()) } == true
                    && input.memory.matchedRepositories[repositoryId] != nil
                guard onDeliveryBranch || remembered || onMainOfDeliveringRepository else { continue }
                let id = Delivery.id(accountId: entry.accountId, repositoryId: repositoryId, runId: run.id)
                guard seen.insert(id).inserted else { continue }
                result.append(Candidate(
                    id: id, accountId: entry.accountId, repository: entry.repository, run: run, link: link, start: start,
                    showsBeforeMatch: onDeliveryBranch || remembered,
                    pushedAt: pushTime(of: run, start: start, events: entry.events)
                ))
            }
        }
        return result
    }

    /// The push on the run's branch just before it started (within
    /// `pushWindow`).
    static func pushTime(of run: CodePipelineRun, start: Date, events: [CodeActivityEvent]) -> Date? {
        guard let branch = run.branch else { return nil }
        return events
            .filter { $0.kind == .push && $0.ref == branch && $0.date <= start && start.timeIntervalSince($0.date) <= pushWindow }
            .map(\.date)
            .max()
    }

    // MARK: Matching

    /// The window a run's builds may reach the store in.
    static func window(of candidate: Candidate, now: Date) -> ClosedRange<Date> {
        let end = (candidate.run.finishedAt ?? max(now, candidate.start)).addingTimeInterval(grace)
        return candidate.start...max(end, candidate.start)
    }

    /// Each build to the latest-started candidate whose window holds it
    /// (rule 3); per run and app, the latest build.
    static func assign(builds: [String: [DeliveryStoreBuild]], to candidates: [Candidate], now: Date) -> [String: [DeliveryTarget]] {
        var byRunAndApp: [String: [String: DeliveryTarget]] = [:]
        for (appKey, appBuilds) in builds.sorted(by: { $0.key < $1.key }) {
            let claimants = candidates.compactMap { candidate -> (Candidate, DeliveryApp)? in
                guard let app = candidate.link.apps.first(where: { $0.key == appKey }) else { return nil }
                return (candidate, app)
            }
            guard !claimants.isEmpty else { continue }
            for build in appBuilds {
                let holding = claimants.filter { claimant in
                    let window = window(of: claimant.0, now: now)
                    return build.latest >= window.lowerBound && build.earliest <= window.upperBound
                }
                guard let (winner, app) = holding.max(by: { ($0.0.start, $0.0.id) < ($1.0.start, $1.0.id) }) else { continue }
                let target = DeliveryTarget(app: app, build: build)
                if let current = byRunAndApp[winner.id]?[appKey], (current.build.latest, current.build.id) >= (build.latest, build.id) {
                    continue
                }
                byRunAndApp[winner.id, default: [:]][appKey] = target
            }
        }
        return byRunAndApp.mapValues { Array($0.values) }
    }

    // MARK: States and stages

    static func delivery(for candidate: Candidate, targets: [DeliveryTarget], now: Date) -> Delivery? {
        let run = candidate.run
        guard !targets.isEmpty || candidate.showsBeforeMatch else { return nil }

        let state: DeliveryState
        if run.status == .failed {
            state = .failed
        } else if !targets.isEmpty {
            if targets.contains(where: { $0.build.state == .failed }) {
                state = .failed
            } else if targets.contains(where: { $0.build.state == .processing }) {
                state = .processing
            } else {
                state = .ready
            }
        } else {
            switch run.status {
            case .running, .queued:
                state = .running
            case .succeeded, .neutral:
                guard let finished = run.finishedAt, now <= finished.addingTimeInterval(grace) else { return nil }
                state = .waitingForStore
            case .failed, .cancelled, .skipped:
                return nil
            }
        }

        let stages = stages(run: run, start: candidate.start, pushedAt: candidate.pushedAt, targets: targets, state: state)
        return Delivery(
            id: candidate.id,
            accountId: candidate.accountId,
            repository: candidate.repository,
            run: run,
            apps: candidate.link.apps,
            link: candidate.link.kind,
            targets: targets,
            state: state,
            stages: stages,
            endedAt: endedAt(run: run, targets: targets, state: state)
        )
    }

    static func endedAt(run: CodePipelineRun, targets: [DeliveryTarget], state: DeliveryState) -> Date? {
        switch state {
        case .running, .waitingForStore, .processing:
            return nil
        case .ready:
            return targets.map(\.build.readyAt).max()
        case .failed:
            if run.status == .failed { return run.finishedAt ?? run.startedAt }
            return targets.filter { $0.build.state == .failed }.map(\.build.readyAt).max() ?? run.finishedAt
        }
    }

    static func stages(run: CodePipelineRun, start: Date, pushedAt: Date?, targets: [DeliveryTarget], state: DeliveryState) -> [DeliveryStage] {
        let ciFailed = run.status == .failed
        let uploadedAt = targets.map(\.build.latest).min()
        let testFlight = targets.filter { $0.store == .testFlight }

        let push = DeliveryStage(kind: .push, status: .done, startedAt: pushedAt ?? start, endedAt: pushedAt ?? start)

        let ci: DeliveryStage
        if ciFailed {
            ci = DeliveryStage(kind: .ci, status: .failed, startedAt: start, endedAt: run.finishedAt)
        } else if run.isLive && targets.isEmpty {
            ci = DeliveryStage(kind: .ci, status: .current, startedAt: start, endedAt: nil)
        } else {
            ci = DeliveryStage(kind: .ci, status: .done, startedAt: start, endedAt: run.finishedAt ?? uploadedAt)
        }

        let upload: DeliveryStage
        if ciFailed {
            upload = DeliveryStage(kind: .upload, status: .notStarted)
        } else if let uploadedAt {
            upload = DeliveryStage(kind: .upload, status: .done, startedAt: uploadedAt, endedAt: uploadedAt)
        } else if state == .waitingForStore {
            upload = DeliveryStage(kind: .upload, status: .current, startedAt: run.finishedAt, endedAt: nil)
        } else {
            upload = DeliveryStage(kind: .upload, status: .notStarted)
        }

        let processing: DeliveryStage
        if ciFailed || uploadedAt == nil {
            processing = DeliveryStage(kind: .processing, status: .notStarted)
        } else if testFlight.isEmpty {
            processing = DeliveryStage(kind: .processing, status: .skipped)
        } else {
            let processingStart = testFlight.map(\.build.latest).min()
            if testFlight.contains(where: { $0.build.state == .failed }) {
                processing = DeliveryStage(kind: .processing, status: .failed, startedAt: processingStart,
                                           endedAt: testFlight.filter { $0.build.state == .failed }.map(\.build.readyAt).max())
            } else if testFlight.contains(where: { $0.build.state == .processing }) {
                processing = DeliveryStage(kind: .processing, status: .current, startedAt: processingStart, endedAt: nil)
            } else {
                processing = DeliveryStage(kind: .processing, status: .done, startedAt: processingStart,
                                           endedAt: testFlight.compactMap(\.build.processedAt).max())
            }
        }

        let ready: DeliveryStage
        if state == .ready {
            let readyAt = targets.map(\.build.readyAt).max()
            ready = DeliveryStage(kind: .ready, status: .done, startedAt: readyAt, endedAt: readyAt)
        } else {
            ready = DeliveryStage(kind: .ready, status: .notStarted)
        }
        return [push, ci, upload, processing, ready]
    }
}

// MARK: - From storage

extension DeliveryDataLoader {

    func input(context: Context, now: Date) async -> DeliveryCorrelator.Input {
        DeliveryCorrelator.Input(
            repositories: context.repositories,
            links: context.links,
            builds: await loadBuilds(of: context.linkedApps),
            memory: context.memory,
            now: now
        )
    }

    /// The deliveries the stored data holds now.
    func deliveries(now: Date, accounts: [String: AccountModel]? = nil) async -> [Delivery] {
        let context = await loadContext(accounts: accounts)
        guard !context.links.isEmpty else { return [] }
        return DeliveryCorrelator.deliveries(await input(context: context, now: now))
    }
}
