import Foundation

/// GitLab pipeline write calls (plan `code-navigation.md`, phase 5), the only
/// writes the app sends to GitLab even though the `api` scope would allow
/// more: retry a pipeline's failed jobs, start a new pipeline on the same
/// ref, cancel, run a pipeline with variables. They take a token with the
/// `api` scope (`read_api` only reads) and the Developer role in the project.
extension GitLabCodeHostProvider: CodeHostCIWriting {

    /// `GET /personal_access_tokens/self`: `api` among the scopes writes,
    /// anything else only reads; then, best effort, the role in the project
    /// (below Developer only reads). `.unknown` when the token can't be read
    /// (an older GitLab, another kind of token).
    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        let token: GitLabTokenSelf
        do {
            (token, _) = try await client.get(GitLabTokenSelf.self, from: try url("/personal_access_tokens/self"))
        } catch {
            Log.print.notice("[GitLab] Write access unknown: \(CodeHostError.from(error).category, privacy: .public)")
            return .unknown
        }
        guard Self.scopesAllowWrites(token.scopes ?? []) else { return .readOnly }
        guard let (project, _) = try? await client.get(GitLabProjectAccess.self, from: try url("/projects/\(repository.externalId)")),
              let level = project.accessLevel else { return .canWrite }
        return level >= GitLabProjectAccess.developer ? .canWrite : .readOnly
    }

    static func scopesAllowWrites(_ scopes: [String]) -> Bool {
        scopes.contains("api")
    }

    /// `POST /pipelines/:pid/retry`: the failed (and cancelled) jobs run
    /// again in the same pipeline.
    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws {
        _ = try await client.write(.post, try pipelineURL(run, in: repository, action: "retry"))
    }

    /// A new pipeline on the run's ref (`POST /pipeline`), or a new merge
    /// request pipeline for a merge request's run; returned.
    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun? {
        if let number = run.pullRequestNumber {
            let url = try url("/projects/\(repository.externalId)/merge_requests/\(number)/pipelines")
            return Self.map(try await client.write(.post, url, body: Optional<CodeHostEmptyBody>.none, as: GitLabPipeline.self))
        }
        guard let ref = run.branch, !ref.isEmpty else { throw CodeHostError.actionRejected }
        return try await createPipeline(ref: ref, variables: [:], in: repository)
    }

    /// `POST /pipelines/:pid/cancel`.
    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws {
        _ = try await client.write(.post, try pipelineURL(run, in: repository, action: "cancel"))
    }

    /// One entry: the project's pipeline (`.gitlab-ci.yml`), with free-form
    /// variables.
    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow] {
        let web = CodeHostWebURL.sanitized(repository.webURL)
        return [CodeWorkflow(id: Self.pipelineWorkflowId, name: PipelineRunDetailCopy.untitled, path: ".gitlab-ci.yml", inputs: [],
                             webURL: web?.appendingPathComponent("-/pipelines/new"), acceptsVariables: true)]
    }

    static let pipelineWorkflowId = "pipeline"

    /// `POST /pipeline` with `ref` and `inputs` as variables (empty values
    /// left out); returns the new pipeline.
    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        try await createPipeline(ref: ref, variables: inputs, in: repository)
    }

    private func createPipeline(ref: String, variables: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun {
        let body = GitLabCreatePipelineBody(
            ref: ref,
            variables: variables.filter { !$0.key.isEmpty }.sorted { $0.key < $1.key }
                .map { GitLabCreatePipelineBody.Variable(key: $0.key, value: $0.value) }
        )
        let url = try url("/projects/\(repository.externalId)/pipeline")
        return Self.map(try await client.write(.post, url, body: body, as: GitLabPipeline.self))
    }

    private func pipelineURL(_ run: CodePipelineRun, in repository: CodeRepository, action: String) throws -> URL {
        try url("/projects/\(repository.externalId)/pipelines/\(CodeHostHTTPClient.segment(run.id))/\(action)")
    }
}

// MARK: - Wire types

/// `GET /personal_access_tokens/self`.
struct GitLabTokenSelf: Decodable {
    let scopes: [String]?
}

/// The role parts of `GET /projects/:id`.
struct GitLabProjectAccess: Decodable {
    struct Permissions: Decodable {
        struct Access: Decodable {
            let accessLevel: Int?

            enum CodingKeys: String, CodingKey {
                case accessLevel = "access_level"
            }
        }

        let projectAccess: Access?
        let groupAccess: Access?

        enum CodingKeys: String, CodingKey {
            case projectAccess = "project_access"
            case groupAccess = "group_access"
        }
    }

    /// GitLab's Developer access level.
    static let developer = 30

    let permissions: Permissions?

    /// The higher of the project and group roles, when either is known.
    var accessLevel: Int? {
        [permissions?.projectAccess?.accessLevel, permissions?.groupAccess?.accessLevel].compactMap { $0 }.max()
    }
}

struct GitLabCreatePipelineBody: Encodable {
    struct Variable: Encodable {
        let key: String
        let value: String
    }

    let ref: String
    let variables: [Variable]
}
