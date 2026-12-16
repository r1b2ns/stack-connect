import Foundation

/// GitHub REST v3 tag and release creation.
///
/// - Lightweight tag: `POST /repos/{r}/git/refs` `{ref: "refs/tags/NAME", sha}`.
/// - Annotated tag: `POST /repos/{r}/git/tags` `{tag, message, object, type:
///   "commit"}` (the tag object), then `POST git/refs` pointing at that
///   object's SHA. Tags made through the API aren't signed: no Verified
///   badge.
/// - Release: `POST /repos/{r}/releases` with `tag_name`, `target_commitish`
///   (a new tag: GitHub creates it on the branch's last commit when the
///   release is published; a draft doesn't create it), `name`, `body`,
///   `draft`, `prerelease` and `make_latest` (`"false"` for a draft or a
///   prerelease).
/// - Notes: `POST /repos/{r}/releases/generate-notes` (merged pull requests
///   and new contributors since `previous_tag_name`, after the repository's
///   `.github/release.yml`).
///
/// Permissions: fine-grained "Contents: Read and write", classic `repo` /
/// `public_repo`. Refusals: a ruleset answers 422 (or 403) "Repository rule
/// violations" → `.blocked`; a taken name 422 "Reference already exists" →
/// `.alreadyExists`; 403 otherwise → `.missingScope`.
extension GitHubCodeHostProvider: CodeTagCreating, CodeReleaseCreating {

    func createTag(_ draft: CodeTagDraft, in repository: CodeRepository) async throws -> CodeTag {
        let base = "/repos/\(repository.fullPath)/git"
        var refSHA = draft.commitSHA
        if let message = draft.message {
            let data = try await client.refWrite(.post, try url("\(base)/tags"),
                                                 body: GitHubTagObjectBody(tag: draft.name, message: message, object: draft.commitSHA),
                                                 classify: Self.classifyRefRefusal)
            refSHA = try CodeHostHTTPClient.decode(GitHubGitObject.self, from: data).sha
        }
        _ = try await client.refWrite(.post, try url("\(base)/refs"),
                                      body: GitHubRefBody(ref: CodeRef.tag(draft.name).fullName, sha: refSHA),
                                      classify: Self.classifyRefRefusal)
        let web = CodeHostWebURL.sanitized(repository.webURL)
        return CodeTag(name: draft.name, commitSHA: draft.commitSHA, date: Date(), message: draft.message, hasRelease: false,
                       webURL: web?.appendingPathComponent("tree/\(draft.name)"))
    }

    func createRelease(_ draft: CodeReleaseDraft, in repository: CodeRepository) async throws -> CodeRelease {
        let body = GitHubReleaseCreateBody(tagName: draft.tagName, targetCommitish: draft.newTagTarget, name: draft.name,
                                           body: draft.notes, draft: draft.isDraft, prerelease: draft.isPrerelease,
                                           makeLatest: draft.gitHubMakeLatest)
        let data = try await client.refWrite(.post, try url("/repos/\(repository.fullPath)/releases"), body: body,
                                             classify: Self.classifyRefRefusal)
        var release = Self.map(try CodeHostHTTPClient.decode(GitHubReleaseDetail.self, from: data))
        release.isLatest = draft.gitHubMakeLatest == "true"
        return release
    }

    func generateReleaseNotes(_ request: CodeReleaseNotesRequest, in repository: CodeRepository) async throws -> String {
        let body = GitHubGenerateNotesBody(tagName: request.tagName, targetCommitish: request.target, previousTagName: request.previousTag)
        let data = try await client.refWrite(.post, try url("/repos/\(repository.fullPath)/releases/generate-notes"), body: body,
                                             classify: Self.classifyRefRefusal)
        return try CodeHostHTTPClient.decode(GitHubGeneratedNotes.self, from: data).body
    }

    func releaseMilestones(in repository: CodeRepository) async throws -> [String] {
        []
    }

    /// GitHub's refusals of a tag or release write.
    static func classifyRefRefusal(status: Int, message: String?, data: Data) -> Error? {
        let text = message ?? ""
        switch status {
        case 403, 409, 422:
            if text.containsAny(["rule violation", "ruleset", "repository rule", "protected"]) {
                return CodeRefWriteError.blocked(hostMessage: message)
            }
            if text.containsAny(["already exists", "already_exists"]) {
                return CodeRefWriteError.alreadyExists
            }
            return status == 403 ? CodeHostError.missingScope : CodeRefWriteError.rejected(hostMessage: message)
        case 400:
            return CodeRefWriteError.rejected(hostMessage: message)
        default:
            return nil
        }
    }
}

// MARK: - Wire types

struct GitHubRefBody: Encodable {
    let ref: String
    let sha: String
}

struct GitHubTagObjectBody: Encodable {
    let tag: String
    let message: String
    let object: String
    var type = "commit"
}

/// A git object GitHub answers with (a tag object).
struct GitHubGitObject: Decodable {
    let sha: String
}

struct GitHubReleaseCreateBody: Encodable {
    let tagName: String
    let targetCommitish: String?
    let name: String
    let body: String
    let draft: Bool
    let prerelease: Bool
    let makeLatest: String

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease
        case tagName = "tag_name"
        case targetCommitish = "target_commitish"
        case makeLatest = "make_latest"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tagName, forKey: .tagName)
        try container.encodeIfPresent(targetCommitish, forKey: .targetCommitish)
        try container.encode(name, forKey: .name)
        try container.encode(body, forKey: .body)
        try container.encode(draft, forKey: .draft)
        try container.encode(prerelease, forKey: .prerelease)
        try container.encode(makeLatest, forKey: .makeLatest)
    }
}

struct GitHubGenerateNotesBody: Encodable {
    let tagName: String
    let targetCommitish: String?
    let previousTagName: String?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case targetCommitish = "target_commitish"
        case previousTagName = "previous_tag_name"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tagName, forKey: .tagName)
        try container.encodeIfPresent(targetCommitish, forKey: .targetCommitish)
        try container.encodeIfPresent(previousTagName, forKey: .previousTagName)
    }
}

struct GitHubGeneratedNotes: Decodable {
    let name: String?
    let body: String
}
