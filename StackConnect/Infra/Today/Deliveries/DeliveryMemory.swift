import Foundation

/// What Today remembers about deliveries between syncs (`today.deliveries`):
/// which runs, workflows on a branch, repositories and apps were matched to
/// a store build (so a `main` run of a workflow that delivered before is a
/// delivery from its first minute, and the sync keeps reading the builds of
/// an app it matched), and which deliveries already ended (notified once).
/// Each entry holds when it was last true; entries older than `retention`
/// are dropped.
struct DeliveryMemory: Codable, Equatable, Sendable {

    static let storageId = "today.deliveries"
    static let retention: TimeInterval = 30 * 24 * 3600
    /// The most entries kept per kind (the newest).
    static let cap = 200

    /// `runKey` → last matched.
    var matchedRuns: [String: Date] = [:]
    /// `workflowBranchKey` → last matched.
    var matchedWorkflowBranches: [String: Date] = [:]
    /// `CodeRepository.id` → last matched.
    var matchedRepositories: [String: Date] = [:]
    /// `DeliveryApp.key` → last matched.
    var matchedApps: [String: Date] = [:]
    /// `Delivery.id` → when it was first seen ended (ready or failed).
    var endedDeliveries: [String: Date] = [:]
    /// The first time deliveries were recorded: deliveries already ended
    /// then are never notified.
    var initializedAt: Date?

    static let empty = DeliveryMemory()

    static func runKey(repositoryId: String, runId: String) -> String {
        "\(repositoryId)|\(runId)"
    }

    /// The repository, the workflow (id, else name) and the branch.
    static func workflowBranchKey(repositoryId: String, run: CodePipelineRun) -> String {
        "\(repositoryId)|\(run.workflowBranchKey)"
    }

    /// Remembers `delivery`'s matches (when it has a target) at `date`.
    mutating func rememberMatches(of delivery: Delivery, at date: Date) {
        guard !delivery.targets.isEmpty else { return }
        let repositoryId = delivery.repository.id
        matchedRuns[Self.runKey(repositoryId: repositoryId, runId: delivery.run.id)] = date
        matchedWorkflowBranches[Self.workflowBranchKey(repositoryId: repositoryId, run: delivery.run)] = date
        matchedRepositories[repositoryId] = date
        for target in delivery.targets {
            matchedApps[target.app.key] = date
        }
    }

    /// Drops what is older than `retention` and keeps the newest `cap` of
    /// each kind.
    mutating func prune(now: Date) {
        let floor = now.addingTimeInterval(-Self.retention)
        func pruned(_ entries: [String: Date]) -> [String: Date] {
            let recent = entries.filter { $0.value >= floor }
            guard recent.count > Self.cap else { return recent }
            let kept = recent.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(Self.cap)
            return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        matchedRuns = pruned(matchedRuns)
        matchedWorkflowBranches = pruned(matchedWorkflowBranches)
        matchedRepositories = pruned(matchedRepositories)
        matchedApps = pruned(matchedApps)
        endedDeliveries = pruned(endedDeliveries)
    }
}
