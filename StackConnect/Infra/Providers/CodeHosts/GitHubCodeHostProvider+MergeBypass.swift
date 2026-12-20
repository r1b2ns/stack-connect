import Foundation

/// GitHub: merging without waiting for the branch rules (the merge sheet's
/// "bypass rules" switch).
///
/// Whether the viewer may bypass is worked out only for a blocked pull
/// request, best effort (any failure reads as "no", the detail still loads):
/// GraphQL `pullRequest.viewerCanMergeAsAdmin` (classic branch protection;
/// `{base}/graphql`, `/api/graphql` on GitHub Enterprise Server), or an
/// active branch ruleset whose `current_user_can_bypass` is `always`,
/// `pull_requests_only` or `exempt` (`GET /rulesets?includes_parents=true`).
///
/// The synchronous merge takes no bypass: a bypass goes through
/// `PUT /pulls/{n}/merge-async` (`merge_action: direct_merge`,
/// `bypass_rules: true`), then `GET /pulls/{n}/merge-async/{uuid}` is read
/// after each of `mergeStatusPollDelays` until `merged`, `enqueued` (merge
/// queue: `.mergeQueued`) or `failed` (`.actionRejected` with GitHub's
/// message). Still `pending` at the end: `.mergeStillProcessing`. A 404 on
/// the request (a server without it): `.bypassUnsupported`, never a silent
/// fallback to the synchronous merge. Same permissions as a merge.
extension GitHubCodeHostProvider {

    // MARK: - Detection

    /// The viewer may merge `number` without waiting for the branch rules.
    /// Never throws: a failure is `false`.
    func viewerCanBypassRules(number: Int, in repository: CodeRepository) async -> Bool {
        async let rulesets = viewerCanBypassRulesets(in: repository)
        if await viewerCanMergeAsAdmin(number: number, in: repository) { return true }
        return await rulesets
    }

    /// GraphQL `viewerCanMergeAsAdmin`: "can bypass branch protections and
    /// merge immediately".
    func viewerCanMergeAsAdmin(number: Int, in repository: CodeRepository) async -> Bool {
        let parts = repository.fullPath.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let endpoint = Self.graphQLURL(for: baseURL) else { return false }
        let body = GitHubGraphQLRequest(
            query: "query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) "
                + "{ pullRequest(number: $number) { viewerCanMergeAsAdmin } } }",
            variables: .init(owner: parts[0], name: parts[1], number: number)
        )
        do {
            let (data, _) = try await client.write(.post, endpoint, body: body)
            let answer = try CodeHostHTTPClient.decode(GitHubViewerCanMergeAsAdminAnswer.self, from: data)
            if answer.errors?.isEmpty == false {
                Log.print.notice("[GitHub] Bypass check: GraphQL answered with errors")
            }
            return answer.data?.repository?.pullRequest?.viewerCanMergeAsAdmin ?? false
        } catch {
            Log.print.notice("[GitHub] Bypass check: GraphQL unreadable (\((error as? CodeHostError)?.category ?? "unknown", privacy: .public))")
            return false
        }
    }

    /// An active branch ruleset (the repository's or a parent's) the viewer
    /// may bypass.
    func viewerCanBypassRulesets(in repository: CodeRepository) async -> Bool {
        do {
            let rulesetsURL = try url("/repos/\(repository.fullPath)/rulesets", query: [("includes_parents", "true"), ("per_page", "100")])
            guard let data = try await client.settingsRead(rulesetsURL) else { return false }
            let rulesets = try CodeHostHTTPClient.decode([CodeHostLossy<GitHubRulesetBypassWire>].self, from: data).compactMap(\.value)
            return rulesets.contains(where: \.viewerMayBypass)
        } catch {
            Log.print.notice("[GitHub] Bypass check: rulesets unreadable (\((error as? CodeHostError)?.category ?? "unknown", privacy: .public))")
            return false
        }
    }

    /// The GraphQL endpoint of a REST base URL: `https://api.github.com` →
    /// `https://api.github.com/graphql`; GitHub Enterprise Server's
    /// `https://host/api/v3` → `https://host/api/graphql`.
    static func graphQLURL(for baseURL: URL) -> URL? {
        var text = baseURL.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix("/api/v3") {
            text.removeLast("/v3".count)
        }
        return URL(string: text + "/graphql")
    }

    // MARK: - Merge

    /// `PUT /pulls/{n}/merge-async` bypassing the rules, then followed until
    /// it ends.
    func mergeBypassingRules(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws {
        let path = "/repos/\(repository.fullPath)/pulls/\(pullRequest.number)/merge-async"
        let body = GitHubAsyncMergeBody(
            sha: options.expectedHeadSHA ?? pullRequest.headSHA,
            mergeMethod: Self.mergeMethod(options.method),
            commitTitle: options.method.takesCommitMessage ? options.trimmedTitle : nil,
            commitMessage: options.method.takesCommitMessage ? options.trimmedMessage : nil
        )
        var request = client.authenticatedRequest(try url(path))
        request.httpMethod = CodeHostHTTPClient.WriteMethod.put.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw CodeHostError.invalidResponse
        }
        let (data, response) = try await client.send(request)
        let answer = GitHubAsyncMergeAnswer(data)
        switch response.statusCode {
        case 200, 201, 202:
            if try answer.isMerged() { return }
        case 409:
            // An asynchronous merge of this pull request is already pending:
            // its id comes back, follow that one.
            break
        case 404:
            Log.print.error("[GitHub] Merge bypassing rules failed: not supported (404)")
            throw CodePullRequestWriteError.bypassUnsupported
        default:
            let error = CodeHostHTTPClient.pullRequestWriteError(for: response, data: data, rules: .standard, now: client.now())
                ?? CodeHostError.server(statusCode: response.statusCode)
            let category = (error as? CodePullRequestWriteError)?.category ?? (error as? CodeHostError)?.category ?? "unknown"
            Log.print.error("[GitHub] Merge bypassing rules failed: \(category, privacy: .public) (\(response.statusCode))")
            throw error
        }
        guard let id = answer.id else {
            if response.statusCode == 409 {
                throw CodePullRequestWriteError.actionRejected(hostMessage: CodeHostHTTPClient.hostMessage(in: data))
            }
            // Accepted without an id to follow: the reload tells.
            Log.print.notice("[GitHub] Merge bypassing rules accepted without an id")
            return
        }
        try await followAsyncMerge(id, path: path)
    }

    /// `GET merge-async/{id}` after each of `mergeStatusPollDelays` until
    /// the merge ends.
    private func followAsyncMerge(_ id: String, path: String) async throws {
        let statusURL = try url("\(path)/\(CodeHostHTTPClient.segment(id))")
        for delay in mergeStatusPollDelays {
            do {
                try await Task.sleep(for: delay)
            } catch {
                throw CodePullRequestWriteError.mergeStillProcessing
            }
            do {
                let (data, _) = try await client.get(statusURL)
                if try GitHubAsyncMergeAnswer(data).isMerged() { return }
            } catch let error as CodePullRequestWriteError {
                throw error
            } catch let error as CodeHostError where error == .missingScope || error == .invalidToken {
                throw error
            } catch {
                // A hiccup while GitHub works: read again.
                continue
            }
        }
        Log.print.notice("[GitHub] Merge bypassing rules still pending")
        throw CodePullRequestWriteError.mergeStillProcessing
    }
}

// MARK: - Wire types

/// A GraphQL request.
struct GitHubGraphQLRequest: Encodable {
    struct Variables: Encodable {
        let owner: String
        let name: String
        let number: Int
    }

    let query: String
    let variables: Variables
}

/// `repository.pullRequest.viewerCanMergeAsAdmin`.
struct GitHubViewerCanMergeAsAdminAnswer: Decodable {
    struct Payload: Decodable {
        let repository: Repository?
    }

    struct Repository: Decodable {
        let pullRequest: PullRequest?
    }

    struct PullRequest: Decodable {
        let viewerCanMergeAsAdmin: Bool?
    }

    struct GraphQLError: Decodable {
        let message: String?
    }

    let data: Payload?
    let errors: [CodeHostLossy<GraphQLError>]?
}

/// A ruleset of `GET /rulesets`, as far as bypassing goes.
struct GitHubRulesetBypassWire: Decodable {
    let enforcement: String?
    /// `branch`, `tag`, `push` (missing on older servers: a branch ruleset).
    let target: String?
    /// `always`, `pull_requests_only`, `never`, `exempt`.
    let currentUserCanBypass: String?

    enum CodingKeys: String, CodingKey {
        case enforcement, target
        case currentUserCanBypass = "current_user_can_bypass"
    }

    /// Active, on branches, and the viewer may bypass it on a pull request.
    var viewerMayBypass: Bool {
        guard enforcement == "active", target == nil || target == "branch" else { return false }
        return ["always", "pull_requests_only", "exempt"].contains(currentUserCanBypass ?? "")
    }
}

/// `PUT /pulls/{n}/merge-async`'s body.
struct GitHubAsyncMergeBody: Encodable {
    let sha: String?
    let mergeMethod: String
    let commitTitle: String?
    let commitMessage: String?
    var mergeAction = "direct_merge"
    var bypassRules = true

    enum CodingKeys: String, CodingKey {
        case sha
        case mergeMethod = "merge_method"
        case commitTitle = "commit_title"
        case commitMessage = "commit_message"
        case mergeAction = "merge_action"
        case bypassRules = "bypass_rules"
    }
}

/// An asynchronous merge's answer, read loosely (its shape isn't pinned
/// down): the id to follow (`uuid`, else `id`), its `status` and GitHub's
/// `message`.
struct GitHubAsyncMergeAnswer {
    let id: String?
    let status: String?
    let message: String?

    init(_ data: Data) {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        func text(_ key: String) -> String? {
            switch object[key] {
            case let value as String where !value.isEmpty: return value
            case let value as NSNumber: return value.stringValue
            default: return nil
            }
        }
        id = text("uuid") ?? text("id")
        status = text("status")?.lowercased()
        message = text("message").map { String($0.prefix(CodePullRequestReviewLimits.hostMessageLength)) }
    }

    /// `true` once merged; throws when queued or failed; `false` while
    /// pending (or not said).
    func isMerged() throws -> Bool {
        switch status {
        case "merged"?:
            return true
        case "enqueued"?:
            throw CodePullRequestWriteError.mergeQueued
        case "failed"?:
            throw CodePullRequestWriteError.actionRejected(hostMessage: message)
        default:
            return false
        }
    }
}
