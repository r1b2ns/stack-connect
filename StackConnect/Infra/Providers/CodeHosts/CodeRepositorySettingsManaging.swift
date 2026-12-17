import Foundation

// Repository settings (repository home "…" › Repository Settings). Rides on
// `FeatureFlags.allowsCodeBrowsing` like the repository home (no flag of its
// own). Writes need an admin-level token and role:
//
// - GitHub: fine-grained "Administration: Read and write" (classic `repo` /
//   `public_repo`), and the person must be a repository admin
//   (`permissions.admin`).
// - GitLab: the `api` scope, Maintainer or above (Owner to archive).
// - Azure DevOps: "Code (Read, write, & manage)" for the repository object,
//   "Code (Read & write)" plus "Edit policies" for branch policies.
//
// A token that lacks the scope is `CodeHostError.missingScope` (the read-only
// banner); a role that can't is `CodeRepositorySettingsError.notAdmin`.

/// Read and change a repository's settings (GitHub, GitLab, Azure DevOps).
protocol CodeRepositorySettingsManaging: Sendable {
    var host: CodeHostKind { get }

    /// The repository's settings, with the person's access to them.
    func repositorySettings(of repository: CodeRepository) async throws -> CodeRepositorySettings

    /// Saves one change. Throws `CodeRepositorySettingsError.notApplied` when
    /// the host answered OK but kept the old value.
    func apply(_ change: CodeRepositorySettingChange, to repository: CodeRepository) async throws

    /// `branch`'s rules, `nil` when it has none (GitHub: not protected;
    /// GitLab: not a protected branch; Azure DevOps: never `nil`, a branch
    /// without policies has them all off).
    func branchRules(for branch: String, in repository: CodeRepository) async throws -> CodeBranchRules?

    /// Saves `rules` in one go (the sheet's Save) and returns them as the
    /// host now has them.
    func saveBranchRules(_ rules: CodeBranchRules, in repository: CodeRepository) async throws -> CodeBranchRules

    /// Removes `branch`'s protection / policies.
    func removeBranchRules(for branch: String, in repository: CodeRepository) async throws
}

extension CodeHostKind {

    /// The repository's settings page on the web (transfer, delete, what
    /// the app doesn't edit).
    func settingsWebURL(of repository: CodeRepository) -> URL? {
        guard let web = CodeHostWebURL.sanitized(repository.webURL) else { return nil }
        switch self {
        case .github:      return web.appendingPathComponent("settings")
        case .gitlab:      return web.appendingPathComponent("-/edit")
        case .azureDevOps:
            // `{org}/{project}/_git/{repo}` → `{org}/{project}/_settings/repositories`.
            let text = web.absoluteString
            guard let range = text.range(of: "/_git/") else { return web }
            return URL(string: String(text[..<range.lowerBound]) + "/_settings/repositories")
        }
    }

    /// GitHub's rulesets page.
    func rulesetsWebURL(of repository: CodeRepository) -> URL? {
        guard self == .github, let web = CodeHostWebURL.sanitized(repository.webURL) else { return nil }
        return web.appendingPathComponent("settings/rules")
    }
}

// MARK: - HTTP

extension CodeHostHTTPClient {

    /// `method url` with `body` (JSON, none when `nil`) for a settings write:
    /// the body of a 2xx answer. A refusal goes through `classify` first
    /// (status, the host's message, the raw body); what it leaves is mapped
    /// like any write (403 `.missingScope`, 422 `.rejected`…). Never logs
    /// the URL, the body or the message.
    func settingsWrite(_ method: WriteMethod, _ url: URL, body: Data?,
                       classify: (Int, String?, Data) -> Error?) async throws -> Data {
        var request = authenticatedRequest(url)
        request.httpMethod = method.rawValue
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await send(request)
        guard !(200..<300).contains(response.statusCode) else { return data }
        let isRateLimit = response.statusCode == 429
            || response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
            || response.value(forHTTPHeaderField: "Retry-After") != nil
        let message = Self.hostMessage(in: data)
        var error: Error? = isRateLimit ? nil : classify(response.statusCode, message, data)
        if error == nil, !isRateLimit, [400, 409, 422].contains(response.statusCode) {
            error = CodeRepositorySettingsError.rejected(hostMessage: message)
        }
        let thrown = error ?? Self.writeError(for: response, now: now()) ?? CodeHostError.server(statusCode: response.statusCode)
        let category = (thrown as? CodeRepositorySettingsError)?.category ?? (thrown as? CodeHostError)?.category ?? "unknown"
        Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) settings write failed: \(category, privacy: .public) (\(response.statusCode))")
        throw thrown
    }

    /// `GET url` for a settings read: the body of a 2xx answer, `nil` for a
    /// 404 (a branch without protection, a feature turned off). A refusal
    /// goes through `classify` first, then is mapped like any read.
    func settingsRead(_ url: URL, classify: (Int, String?, Data) -> Error? = { _, _, _ in nil }) async throws -> Data? {
        let (data, response) = try await send(authenticatedRequest(url))
        switch response.statusCode {
        case 200..<300:
            return data
        case 404:
            return nil
        default:
            let isRateLimit = response.statusCode == 429
                || response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
                || response.value(forHTTPHeaderField: "Retry-After") != nil
            let thrown = (isRateLimit ? nil : classify(response.statusCode, Self.hostMessage(in: data), data))
                ?? Self.error(for: response, now: now()) ?? CodeHostError.server(statusCode: response.statusCode)
            let category = (thrown as? CodeRepositorySettingsError)?.category ?? (thrown as? CodeHostError)?.category ?? "unknown"
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) settings read failed: \(category, privacy: .public) (\(response.statusCode))")
            throw thrown
        }
    }

    /// `settingsWrite` with `body` encoded as JSON.
    func settingsWrite(_ method: WriteMethod, _ url: URL, json body: some Encodable,
                       classify: (Int, String?, Data) -> Error?) async throws -> Data {
        let data: Data
        do {
            data = try JSONEncoder().encode(body)
        } catch {
            throw CodeHostError.invalidResponse
        }
        return try await settingsWrite(method, url, body: data, classify: classify)
    }
}
