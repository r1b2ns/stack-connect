import Foundation

/// GitLab REST v4 tag and release creation.
///
/// - Tag: `POST /projects/:id/repository/tags` `{tag_name, ref, message?}`;
///   a message makes it annotated. Unsigned.
/// - Release: `POST /projects/:id/releases` with `tag_name`, `ref` (a new
///   tag: created from it), `tag_message` (annotated new tag), `name`,
///   `description`, `milestones[]`, `released_at` (ISO 8601; a future date
///   makes an "Upcoming release") and `assets.links[]` `{name, url,
///   link_type}`. No draft, prerelease or "latest": the newest
///   `released_at` is the latest.
/// - Notes: GitLab doesn't generate them; the app lists the commits between
///   the previous tag and the target (`/repository/compare`, through
///   `commits(in:since:until:)`) with `CodeReleaseNotesBuilder`.
/// - Milestones: `GET /projects/:id/milestones?state=active`.
///
/// Permissions: the `api` scope and the Developer role or above. A tag
/// matching a protected pattern needs Maintainer (or the rule's allowed
/// users): 403 "not allowed" / "protected" → `.blocked`; 403
/// `insufficient_scope` → `.missingScope`; 400 "already exists" →
/// `.alreadyExists`.
extension GitLabCodeHostProvider: CodeTagCreating, CodeReleaseCreating {

    func createTag(_ draft: CodeTagDraft, in repository: CodeRepository) async throws -> CodeTag {
        let body = GitLabTagCreateBody(tagName: draft.name, ref: draft.commitSHA, message: draft.message)
        let data = try await client.refWrite(.post, try url("/projects/\(repository.externalId)/repository/tags"), body: body,
                                             classify: Self.classifyRefRefusal)
        let tag = try CodeHostHTTPClient.decode(GitLabTag.self, from: data)
        let message = tag.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let web = CodeHostWebURL.sanitized(repository.webURL)
        return CodeTag(
            name: tag.name,
            commitSHA: tag.commit?.id ?? draft.commitSHA,
            date: CodeHostDate.parse(tag.commit?.committedDate) ?? CodeHostDate.parse(tag.commit?.createdAt) ?? Date(),
            commitTitle: tag.commit?.title,
            commitAuthor: tag.commit?.authorName,
            message: (message?.isEmpty ?? true) ? nil : message,
            hasRelease: tag.release != nil,
            webURL: web?.appendingPathComponent("-/tags/\(tag.name)")
        )
    }

    func createRelease(_ draft: CodeReleaseDraft, in repository: CodeRepository) async throws -> CodeRelease {
        let body = GitLabReleaseCreateBody(
            tagName: draft.tagName,
            ref: draft.newTagTarget,
            tagMessage: draft.newTagTarget == nil ? nil : draft.tagMessage.flatMap { $0.isEmpty ? nil : $0 },
            name: draft.name,
            description: draft.notes,
            milestones: draft.milestones.isEmpty ? nil : draft.milestones,
            releasedAt: draft.releasedAt.map(GitHubCodeHostProvider.isoDate),
            assets: draft.links.isEmpty ? nil : GitLabReleaseCreateBody.Assets(links: draft.links.map {
                GitLabReleaseCreateBody.Link(name: $0.name, url: $0.url.absoluteString, linkType: $0.type.rawValue)
            })
        )
        let data = try await client.refWrite(.post, try url("/projects/\(repository.externalId)/releases"), body: body,
                                             classify: Self.classifyRefRefusal)
        return Self.map(try CodeHostHTTPClient.decode(GitLabRelease.self, from: data))
    }

    func generateReleaseNotes(_ request: CodeReleaseNotesRequest, in repository: CodeRepository) async throws -> String {
        let commits = try await commits(in: repository, since: request.previousTag, until: request.target ?? request.tagName)
        return CodeReleaseNotesBuilder.notes(commits: commits, since: request.previousTag)
    }

    func releaseMilestones(in repository: CodeRepository) async throws -> [String] {
        let (milestones, _) = try await client.get([GitLabMilestone].self, from: try url(
            "/projects/\(repository.externalId)/milestones",
            query: [("state", "active"), ("per_page", "100")]
        ))
        return milestones.map(\.title)
    }

    /// GitLab's refusals of a tag or release write.
    static func classifyRefRefusal(status: Int, message: String?, data: Data) -> Error? {
        let text = message ?? ""
        switch status {
        case 403:
            if text.containsAny(["insufficient_scope"]) { return CodeHostError.missingScope }
            if text.containsAny(["protect", "not allowed", "maintainer"]) {
                return CodeRefWriteError.blocked(hostMessage: message)
            }
            return CodeHostError.missingScope
        case 400, 409, 422:
            if text.containsAny(["already exists"]) { return CodeRefWriteError.alreadyExists }
            return CodeRefWriteError.rejected(hostMessage: message)
        default:
            return nil
        }
    }
}

// MARK: - Wire types

struct GitLabTagCreateBody: Encodable {
    let tagName: String
    let ref: String
    let message: String?

    enum CodingKeys: String, CodingKey {
        case ref, message
        case tagName = "tag_name"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tagName, forKey: .tagName)
        try container.encode(ref, forKey: .ref)
        try container.encodeIfPresent(message, forKey: .message)
    }
}

struct GitLabReleaseCreateBody: Encodable {

    struct Link: Encodable {
        let name: String
        let url: String
        let linkType: String

        enum CodingKeys: String, CodingKey {
            case name, url
            case linkType = "link_type"
        }
    }

    struct Assets: Encodable {
        let links: [Link]
    }

    let tagName: String
    let ref: String?
    let tagMessage: String?
    let name: String
    let description: String
    let milestones: [String]?
    let releasedAt: String?
    let assets: Assets?

    enum CodingKeys: String, CodingKey {
        case ref, name, description, milestones, assets
        case tagName = "tag_name"
        case tagMessage = "tag_message"
        case releasedAt = "released_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tagName, forKey: .tagName)
        try container.encodeIfPresent(ref, forKey: .ref)
        try container.encodeIfPresent(tagMessage, forKey: .tagMessage)
        try container.encode(name, forKey: .name)
        try container.encode(description, forKey: .description)
        try container.encodeIfPresent(milestones, forKey: .milestones)
        try container.encodeIfPresent(releasedAt, forKey: .releasedAt)
        try container.encodeIfPresent(assets, forKey: .assets)
    }
}

struct GitLabMilestone: Decodable {
    let title: String
}
