import Foundation
@testable import StackConnect

/// A stored white label (plan `today.md` §7, the user's example): an Azure
/// DevOps repository named like two App Store apps (`amperia-ios` for
/// `com.northwind.amperia[.qa]`, the strong rule), its runs
/// and the apps' TestFlight builds, all in one `MockPersistentStorable`.
@MainActor
final class DeliveryWorld {

    let storage = MockPersistentStorable()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let flags = FeatureFlags.testing([.today: true, .azureDevOpsAccounts: true])

    let asc = AccountModel(id: "asc", name: "Northwind", providerType: .apple)
    let azure = AccountModel(id: "az", name: "Northwind", providerType: .azureDevOps, authMethod: .accessToken)
    let repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/amperia-ios", id: "wl")
    let amperia = AppModel(id: "a1", name: "Amperia", bundleId: "com.northwind.amperia", platform: "IOS", accountId: "asc")
    let amperiaQA = AppModel(id: "a2", name: "Amperia QA", bundleId: "com.northwind.amperia.qa", platform: "IOS", accountId: "asc")

    func minutes(_ value: Double) -> Date { now.addingTimeInterval(value * 60) }

    /// Accounts and apps.
    func seed() async throws {
        try await storage.save(asc, id: asc.id)
        try await storage.save(azure, id: azure.id)
        for app in [amperia, amperiaQA] {
            try await storage.save(app, id: "\(app.accountId).\(app.id)")
        }
    }

    func run(_ id: String, branch: String = "deploy/qa/amperia", startedMinutesAgo: Double, durationMinutes: Double? = nil,
             conclusion: CodePipelineConclusion = .succeeded) -> CodePipelineRun {
        let finished = durationMinutes.map { minutes(-startedMinutesAgo + $0) }
        return CodePipelineRun(id: id, name: "Deploy QA", branch: branch, commitSHA: "0123456789abcdef", state: finished == nil ? .running : .completed,
                               conclusion: finished == nil ? nil : conclusion, rawStatus: "x", startedAt: minutes(-startedMinutesAgo),
                               finishedAt: finished, webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_build/results?buildId=\(id)"),
                               workflowId: "12", title: "Bump to 3.6.0", author: "Avery")
    }

    func storeRuns(_ runs: [CodePipelineRun]) async throws {
        let snapshot = CodeHostRepositorySnapshot(accountId: azure.id, repository: repository, runs: runs, pullRequests: [], tags: [],
                                                  tagsFirstSeenAt: [:], fetchedAt: now)
        try await storage.save(snapshot, id: snapshot.storageId)
    }

    func build(_ id: String, number: String = "2041", state: String, uploadedMinutesAgo: Double) -> BuildModel {
        BuildModel(id: id, version: number, marketingVersion: "3.6.0", processingState: state,
                   uploadedDate: minutes(-uploadedMinutesAgo), platform: "IOS")
    }

    func storeBuilds(_ builds: [BuildModel], app: AppModel? = nil, processedAt: Date? = nil) async throws {
        let app = app ?? amperiaQA
        var history = DeliveryTestFlightBuilds.merged(fresh: builds, previous: nil, accountId: asc.id, appId: app.id, now: now)
        if let processedAt {
            history.builds = history.builds.map { var build = $0; build.processedAt = processedAt; return build }
        }
        try await storage.save(history, id: history.storageId)
    }

    func deliveries() async -> [Delivery] {
        await DeliveryDataLoader(storage: storage, featureFlags: flags).deliveries(now: now)
    }
}
