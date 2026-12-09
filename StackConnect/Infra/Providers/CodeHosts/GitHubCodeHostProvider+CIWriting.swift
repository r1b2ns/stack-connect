import Foundation

/// GitHub Actions write calls (plan `code-navigation.md`, phase 5), the only
/// writes the app sends to GitHub: re-run the failed jobs or the whole run,
/// cancel, and run a workflow that declares `workflow_dispatch`.
///
/// Permissions (GitHub REST docs, verified 2026-12-08): every one of these
/// endpoints takes, on a fine-grained token, the repository permission
/// "Actions: Read and write"; on a classic token (or an OAuth app token),
/// the `repo` scope. The `workflow` scope is not needed: it only covers
/// changing workflow files.
extension GitHubCodeHostProvider: CodeHostCIWriting {

    /// Classic tokens answer with `X-OAuth-Scopes`: `repo` writes (and
    /// `public_repo` on a public repository); any other list only reads.
    /// Fine-grained tokens send no such header: `.unknown` (the call
    /// decides). A user without push access only reads, whatever the token.
    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        do {
            let (data, response) = try await client.get(try url("/repos/\(repository.fullPath)"))
            let detail = try? CodeHostHTTPClient.decode(GitHubRepository.self, from: data)
            return Self.writeAccess(
                scopesHeader: response.value(forHTTPHeaderField: "X-OAuth-Scopes"),
                permissions: detail?.permissions,
                isPublic: repository.visibility == .public
            )
        } catch {
            Log.print.notice("[GitHub] Write access unknown: \(CodeHostError.from(error).category, privacy: .public)")
            return .unknown
        }
    }

    static func writeAccess(scopesHeader: String?, permissions: GitHubRepository.Permissions?, isPublic: Bool) -> CodeHostWriteAccess {
        if let permissions, permissions.push == false, permissions.maintain != true, permissions.admin != true {
            return .readOnly
        }
        guard let scopesHeader else { return .unknown }
        let scopes = Set(scopesHeader.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        if scopes.contains("repo") { return .canWrite }
        if isPublic, scopes.contains("public_repo") { return .canWrite }
        return .readOnly
    }

    /// `POST /actions/runs/{id}/rerun-failed-jobs` (201).
    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws {
        _ = try await client.write(.post, try runURL(run, in: repository, action: "rerun-failed-jobs"))
    }

    /// `POST /actions/runs/{id}/rerun` (201): a new attempt of the same run.
    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun? {
        _ = try await client.write(.post, try runURL(run, in: repository, action: "rerun"))
        return nil
    }

    /// `POST /actions/runs/{id}/cancel` (202; 409 once it's over).
    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws {
        _ = try await client.write(.post, try runURL(run, in: repository, action: "cancel"))
    }

    /// The active workflows whose file, at `ref`, declares
    /// `workflow_dispatch`, with its inputs (`GitHubWorkflowDispatchParser`).
    /// At most `runnableWorkflowLimit` files are read; a file that can't be
    /// read or followed leaves its workflow out.
    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow] {
        let (list, _) = try await client.get(GitHubWorkflowList.self, from: try url("/repos/\(repository.fullPath)/actions/workflows",
                                                                                     query: [("per_page", "100")]))
        let active = list.workflows.filter { $0.state == "active" && !($0.path ?? "").isEmpty }
            .prefix(Self.runnableWorkflowLimit)
        return await withTaskGroup(of: (Int, CodeWorkflow?).self) { group in
            for (offset, workflow) in active.enumerated() {
                group.addTask {
                    (offset, await dispatchableWorkflow(workflow, in: repository, ref: ref))
                }
            }
            var found: [(Int, CodeWorkflow)] = []
            for await (offset, workflow) in group {
                if let workflow { found.append((offset, workflow)) }
            }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Workflow files read at most by `runnableWorkflows`.
    static let runnableWorkflowLimit = 20

    private func dispatchableWorkflow(_ workflow: GitHubWorkflowList.Workflow, in repository: CodeRepository, ref: String) async -> CodeWorkflow? {
        guard let path = workflow.path else { return nil }
        let encodedPath = path.split(separator: "/").map { CodeHostHTTPClient.segment(String($0)) }.joined(separator: "/")
        do {
            let (file, _) = try await client.get(GitHubContentFile.self, from: try url("/repos/\(repository.fullPath)/contents/\(encodedPath)",
                                                                                     query: [("ref", ref)]))
            guard let text = file.decodedText, let inputs = GitHubWorkflowDispatchParser.inputs(in: text) else { return nil }
            return CodeWorkflow(id: String(workflow.id), name: workflow.name ?? path, path: path, inputs: inputs,
                                webURL: CodeHostWebURL.parse(workflow.htmlURL))
        } catch {
            Log.print.notice("[GitHub] Workflow file not read: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    /// `POST /actions/workflows/{id}/dispatches` with `ref` and the inputs
    /// that have a value. github.com answers 200 with the run's id (read
    /// then); an older API (GitHub Enterprise Server) 204 without it: the
    /// new run is looked for (`findDispatchedRun`), `nil` when it doesn't
    /// show up in time.
    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        let startedAt = Date()
        let values = inputs.filter { !$0.value.isEmpty }
        let body = GitHubDispatchBody(ref: ref, inputs: values.isEmpty ? nil : values)
        let url = try url("/repos/\(repository.fullPath)/actions/workflows/\(CodeHostHTTPClient.segment(workflow.id))/dispatches")
        let (data, _) = try await client.write(.post, url, body: body)
        if !data.isEmpty, let answer = try? CodeHostHTTPClient.decode(GitHubDispatchAnswer.self, from: data),
           let runId = answer.workflowRunId {
            return try? await pipelineRun(id: String(runId), in: repository)
        }
        return await findDispatchedRun(workflowId: workflow.id, ref: ref, since: startedAt, in: repository)
    }

    /// The newest `workflow_dispatch` run of `workflowId` on `ref` created
    /// since `since` (a minute of clock skew allowed), asked after each of
    /// `dispatchLookupDelays`; `nil` when none shows up.
    func findDispatchedRun(workflowId: String, ref: String, since: Date, in repository: CodeRepository) async -> CodePipelineRun? {
        let base = try? url("/repos/\(repository.fullPath)/actions/runs")
        guard let base, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let branch = CodeHostHTTPClient.segment(ref)
        components.percentEncodedQuery = "event=workflow_dispatch&branch=\(branch)&created=%3E%3D\(Self.isoDate(since.addingTimeInterval(-60)))&per_page=10"
        guard let listURL = components.url else { return nil }
        for delay in dispatchLookupDelays {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return nil
            }
            guard let (runs, _) = try? await client.get(GitHubWorkflowRuns.self, from: listURL) else { continue }
            if let run = runs.workflowRuns.first(where: { $0.workflowId.map(String.init) == workflowId }) {
                return Self.map(run)
            }
        }
        Log.print.notice("[GitHub] Dispatched run not found yet")
        return nil
    }

    private func runURL(_ run: CodePipelineRun, in repository: CodeRepository, action: String) throws -> URL {
        try url("/repos/\(repository.fullPath)/actions/runs/\(CodeHostHTTPClient.segment(run.id))/\(action)")
    }
}

// MARK: - Wire types

struct GitHubWorkflowList: Decodable {
    struct Workflow: Decodable {
        let id: Int
        let name: String?
        let path: String?
        /// "active", "disabled_manually", "disabled_inactivity"…
        let state: String?
        let htmlURL: String?

        enum CodingKeys: String, CodingKey {
            case id, name, path, state
            case htmlURL = "html_url"
        }
    }

    let workflows: [Workflow]
}

struct GitHubDispatchBody: Encodable {
    let ref: String
    let inputs: [String: String]?
}

/// The 200 answer of a dispatch on github.com.
struct GitHubDispatchAnswer: Decodable {
    let workflowRunId: Int?

    enum CodingKeys: String, CodingKey {
        case workflowRunId = "workflow_run_id"
    }
}
