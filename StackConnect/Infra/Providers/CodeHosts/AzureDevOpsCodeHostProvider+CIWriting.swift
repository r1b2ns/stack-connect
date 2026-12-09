import Foundation

/// Azure DevOps build write calls (plan `code-navigation.md`, phase 5), the
/// only writes the app sends to Azure DevOps: retry the failed stages of a
/// build, queue its pipeline again on the same branch, cancel, run a YAML
/// pipeline with variables. They take a token with "Build: Read & execute".
/// Azure DevOps has no endpoint that tells a token's scopes: write access is
/// always `.unknown` and the call decides (a 401 / 403 is `.missingScope`).
extension AzureDevOpsCodeHostProvider: CodeHostCIWriting {

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        .unknown
    }

    /// `PATCH build/builds/{id}/stages/{stageRefName}` `{state: retry}` for
    /// each failed stage of the build's timeline. A build without failed
    /// stages (a classic pipeline has none) can't be retried this way:
    /// `.actionRejected`.
    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws {
        let timelinePath = projectPath(repository) + "/_apis/build/builds/\(CodeHostHTTPClient.segment(run.id))/timeline"
        let (data, response) = try await client.get(try url(timelinePath, query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        let records = (try? CodeHostHTTPClient.decode(AzureTimeline.self, from: data))?.records ?? []
        let stages = Self.failedStageNames(in: records)
        guard !stages.isEmpty else { throw CodeHostError.actionRejected }
        for stage in stages {
            let path = projectPath(repository) + "/_apis/build/builds/\(CodeHostHTTPClient.segment(run.id))/stages/\(CodeHostHTTPClient.segment(stage))"
            _ = try await send(.patch, try url(path, query: [("api-version", Self.apiVersion)]), body: AzureStageRetryBody())
        }
    }

    /// The reference names of the failed `Stage` records, in order.
    static func failedStageNames(in records: [AzureTimelineRecord]) -> [String] {
        records.filter { $0.type == "Stage" && $0.result == "failed" }
            .sorted { ($0.order ?? 0) < ($1.order ?? 0) }
            .compactMap { record in record.identifier ?? record.name }
    }

    /// `POST pipelines/{definitionId}/runs` on the run's branch: a new run,
    /// returned (read as a build).
    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun? {
        guard let definitionId = run.workflowId, let branch = run.branch, !branch.isEmpty else { throw CodeHostError.actionRejected }
        return try await queuePipeline(definitionId: definitionId, branch: branch, variables: [:], in: repository)
    }

    /// `PATCH build/builds/{id}` `{status: cancelling}`.
    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws {
        let path = projectPath(repository) + "/_apis/build/builds/\(CodeHostHTTPClient.segment(run.id))"
        _ = try await send(.patch, try url(path, query: [("api-version", Self.apiVersion)]), body: AzureCancelBody())
    }

    /// The enabled YAML pipelines (build definitions) of this repository,
    /// each with free-form variables (Azure DevOps only accepts those marked
    /// settable at queue time).
    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow] {
        let path = projectPath(repository) + "/_apis/build/definitions"
        let (data, response) = try await client.get(try url(path, query: [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("includeAllProperties", "true"),
            ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        let definitions = try CodeHostHTTPClient.decode(AzureList<AzureBuildDefinition>.self, from: data).value
        return definitions
            .filter { $0.queueStatus != "disabled" && ($0.process?.type == nil || $0.process?.type == AzureBuildDefinition.yamlProcess) }
            .sorted { ($0.name ?? "").localizedStandardCompare($1.name ?? "") == .orderedAscending }
            .map { definition in
                CodeWorkflow(id: String(definition.id), name: definition.name ?? String(definition.id),
                             path: definition.process?.yamlFilename, inputs: [],
                             webURL: CodeHostWebURL.parse(definition.links?.web?.href), acceptsVariables: true)
            }
    }

    /// `POST pipelines/{id}/runs` with the branch and `inputs` as variables;
    /// returns the new run.
    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        try await queuePipeline(definitionId: workflow.id, branch: ref, variables: inputs, in: repository)
    }

    /// A tag runs on `refs/tags/<tag>`.
    func dispatch(_ workflow: CodeWorkflow, ref: CodeRef, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        try await queuePipeline(definitionId: workflow.id, branch: ref.fullName, variables: inputs, in: repository)
    }

    private func queuePipeline(definitionId: String, branch: String, variables: [String: String],
                               in repository: CodeRepository) async throws -> CodePipelineRun? {
        let path = projectPath(repository) + "/_apis/pipelines/\(CodeHostHTTPClient.segment(definitionId))/runs"
        let refName = branch.hasPrefix("refs/") ? branch : "refs/heads/\(branch)"
        let kept = variables.filter { !$0.key.isEmpty }
        let body = AzureRunPipelineBody(
            resources: .init(repositories: .init(selfRepository: .init(refName: refName))),
            variables: kept.isEmpty ? nil : kept.mapValues { AzureRunPipelineBody.Variable(value: $0) }
        )
        let data = try await send(.post, try url(path, query: [("api-version", Self.apiVersion)]), body: body)
        let created = try CodeHostHTTPClient.decode(AzurePipelineRun.self, from: data)
        // A pipeline run is a build: read it as one for the normalized run.
        return try await pipelineRun(id: String(created.id), in: repository)
    }

    /// A write call. The token already read this organization, so an
    /// answer of "not authorized" (401, or the sign-in page) means it lacks
    /// "Build: Read & execute": `.missingScope`.
    private func send(_ method: CodeHostHTTPClient.WriteMethod, _ url: URL, body: some Encodable) async throws -> Data {
        do {
            let (data, response) = try await client.write(method, url, body: body)
            try Self.requireWriteAnswer(data, response: response)
            return data
        } catch CodeHostError.invalidToken {
            throw CodeHostError.missingScope
        }
    }

    /// `requireJSON` for an answer that may be empty (202 / 204).
    static func requireWriteAnswer(_ data: Data, response: HTTPURLResponse) throws {
        if response.statusCode == 203 || (!data.isEmpty && (response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? "").contains("text/html")) {
            throw CodeHostError.invalidToken
        }
    }
}

// MARK: - Wire types

struct AzureStageRetryBody: Encodable {
    let state = "retry"
    let forceRetryAllJobs = false
}

struct AzureCancelBody: Encodable {
    let status = "cancelling"
}

struct AzureRunPipelineBody: Encodable {
    struct Resources: Encodable {
        struct Repositories: Encodable {
            struct SelfRepository: Encodable {
                let refName: String
            }

            let selfRepository: SelfRepository

            enum CodingKeys: String, CodingKey {
                case selfRepository = "self"
            }
        }

        let repositories: Repositories
    }

    struct Variable: Encodable {
        let value: String
    }

    let resources: Resources
    let variables: [String: Variable]?
}

/// The answer of `POST pipelines/{id}/runs`: the run, whose id is the
/// build's.
struct AzurePipelineRun: Decodable {
    let id: Int
}

/// A build definition of `GET build/definitions?includeAllProperties=true`.
struct AzureBuildDefinition: Decodable {
    struct Process: Decodable {
        /// 1 classic (designer), 2 YAML.
        let type: Int?
        let yamlFilename: String?
    }

    /// `process.type` of a YAML pipeline.
    static let yamlProcess = 2

    let id: Int
    let name: String?
    /// "enabled", "paused", "disabled".
    let queueStatus: String?
    let process: Process?
    let links: AzureBuild.Links?

    enum CodingKeys: String, CodingKey {
        case id, name, queueStatus, process
        case links = "_links"
    }
}
