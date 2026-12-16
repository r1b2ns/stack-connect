import Foundation

// Tag and release creation (Code › Tags "+", Code › Releases "+"). Rides on
// `FeatureFlags.allowsCodeBrowsing` like the Tags and Releases screens
// (no flag of its own, like pull request reviews). Writes need a token that
// writes the repository's contents: GitHub fine-grained "Contents: Read and
// write" (classic `repo` / `public_repo`), GitLab `api` with the Developer
// role or above, Azure DevOps "Code (Read & write)" with the repository's
// "Create tag" permission. A missing scope is `CodeHostError.missingScope`
// (the "This token only reads" banner); a rule that forbids the tag
// (GitHub ruleset, GitLab protected tag, Azure DevOps permission) is
// `CodeRefWriteError.blocked`.

/// Create a tag (GitHub, GitLab, Azure DevOps). Tags can't be edited
/// afterwards: a wrong one is deleted on the host and created again.
protocol CodeTagCreating: Sendable {
    var host: CodeHostKind { get }

    /// Creates `draft` (annotated when it has a message) and returns it as
    /// the Tags screen lists it. Tags created through the API are unsigned.
    func createTag(_ draft: CodeTagDraft, in repository: CodeRepository) async throws -> CodeTag
}

/// Create a release (GitHub, GitLab; Azure DevOps has no releases: there a
/// "Release" is a deploy pipeline). Binaries are out of scope: GitHub
/// uploads them to another host, GitLab only keeps links.
protocol CodeReleaseCreating: Sendable {
    var host: CodeHostKind { get }

    /// Creates `draft` (with its tag when `newTagTarget` is set) and returns
    /// it as the Releases screen lists it.
    func createRelease(_ draft: CodeReleaseDraft, in repository: CodeRepository) async throws -> CodeRelease

    /// Markdown notes for `request`: GitHub generates them
    /// (`releases/generate-notes`, honouring `.github/release.yml`); GitLab
    /// has nothing alike, the app lists the commits since the previous tag
    /// (`CodeReleaseNotesBuilder`).
    func generateReleaseNotes(_ request: CodeReleaseNotesRequest, in repository: CodeRepository) async throws -> String

    /// The milestones a release can be linked to (GitLab's active ones);
    /// GitHub has none.
    func releaseMilestones(in repository: CodeRepository) async throws -> [String]
}

extension CodeHostKind {

    /// Tags can be created on every host.
    var supportsTagCreation: Bool { true }

    /// Releases can be created where they exist (GitHub, GitLab).
    var supportsReleaseCreation: Bool { supports(.releases) }
}

// MARK: - HTTP

extension CodeHostHTTPClient {

    /// `method url` with `body` as JSON for a tag or release write: the body
    /// of a 2xx answer. A refusal goes through `classify` first (status,
    /// the host's message, the raw body); what it leaves (`nil`) is mapped
    /// like any write (`writeError(for:now:)`: 403 `.missingScope`, 409 /
    /// 422 `.actionRejected`…). Never logs the URL, the body or the message.
    func refWrite(_ method: WriteMethod, _ url: URL, body: some Encodable,
                  classify: (Int, String?, Data) -> Error?) async throws -> Data {
        var request = authenticatedRequest(url)
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw CodeHostError.invalidResponse
        }
        let (data, response) = try await send(request)
        guard !(200..<300).contains(response.statusCode) else { return data }
        let isRateLimit = response.statusCode == 429
            || response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
            || response.value(forHTTPHeaderField: "Retry-After") != nil
        let error: Error = (isRateLimit ? nil : classify(response.statusCode, Self.hostMessage(in: data), data))
            ?? Self.writeError(for: response, now: now())
            ?? CodeHostError.server(statusCode: response.statusCode)
        let category = (error as? CodeRefWriteError)?.category ?? (error as? CodeHostError)?.category ?? "unknown"
        Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) ref write failed: \(category, privacy: .public) (\(response.statusCode))")
        throw error
    }
}

extension String {

    /// Case-insensitive `contains` of any of `needles`.
    func containsAny(_ needles: [String]) -> Bool {
        let lowered = lowercased()
        return needles.contains { lowered.contains($0.lowercased()) }
    }
}
