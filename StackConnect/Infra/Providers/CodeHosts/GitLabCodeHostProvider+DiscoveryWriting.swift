import Foundation

/// GitLab REST v4 discovery writes (plan `code-repositories-and-feed.md`,
/// phase 4): star (`POST /projects/:id/star` / `unstar`), watch (`PUT
/// /projects/:id/notification_settings` `level=watch`, back to `global`)
/// and fork (`POST /projects/:id/fork`, then `import_status` until
/// `finished`). Destinations: the token user's namespace, then the groups
/// where they may create projects (`GET /groups?min_access_level=30`).
///
/// They take a token with the `api` scope (`read_api` only reads: 403).
extension GitLabCodeHostProvider: CodeRepositoryDiscoveryWriting {

    /// 201, or 304 when it already was (starred / not starred): done either
    /// way.
    func setStarred(_ starred: Bool, repository: CodeRepository) async throws {
        let action = starred ? "star" : "unstar"
        do {
            _ = try await client.write(.post, try url("/projects/\(repository.externalId)/\(action)"))
        } catch CodeHostError.server(statusCode: 304) {
            return
        }
    }

    /// The Watch level, or back to the global one.
    func setWatching(_ watching: Bool, repository: CodeRepository) async throws {
        _ = try await client.write(.put, try url("/projects/\(repository.externalId)/notification_settings"),
                                   body: GitLabNotificationLevelBody(level: watching ? "watch" : "global"))
    }

    /// The user's namespace, then the groups where they are Developer or
    /// more (one page of 100), by full path.
    func forkDestinations(for repository: CodeRepository) async throws -> [CodeForkDestination] {
        async let groups = client.get([GitLabGroup].self, from: try url("/groups", query: [
            ("min_access_level", "30"), ("order_by", "path"), ("sort", "asc"), ("per_page", "100")
        ]))
        let user = try await currentUser()
        let source = repository.namespace.lowercased()
        var destinations = [CodeForkDestination(id: user.login, name: user.login, kind: .personal,
                                                isSource: user.login.lowercased() == source)]
        destinations += try await groups.0.map { group in
            CodeForkDestination(id: group.fullPath, name: group.fullPath, kind: .group, isSource: group.fullPath.lowercased() == source)
        }
        return destinations
    }

    /// `POST /projects/:id/fork` with `namespace_path` (none: the user's),
    /// `name` and its `path`, and `branches` (the default branch only).
    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository {
        let body = GitLabForkBody(
            namespacePath: namespace,
            name: name,
            path: name.map(Self.projectPath),
            branches: defaultBranchOnly ? repository.defaultBranch : nil
        )
        let created = try await client.write(.post, try url("/projects/\(repository.externalId)/fork"), body: body,
                                             as: GitLabForkedProject.self)
        return Self.map(created.project)
    }

    /// `import_status`: `finished` (or `none`: nothing to import) is ready,
    /// `failed` failed, anything else (`scheduled`, `started`) still going.
    func forkReadiness(of fork: CodeRepository) async throws -> CodeForkReadiness {
        do {
            let (project, _) = try await client.get(GitLabForkedProject.self, from: try url("/projects/\(fork.externalId)"))
            return Self.forkReadiness(importStatus: project.importStatus, project: Self.map(project.project))
        } catch CodeHostError.notFound {
            return .creating
        }
    }

    static func forkReadiness(importStatus: String?, project: CodeRepository) -> CodeForkReadiness {
        switch importStatus {
        case nil, "finished", "none": return .ready(project)
        case "failed":                return .failed
        default:                      return .creating
        }
    }

    /// A project path from a name: lowercased, runs of anything but
    /// letters, digits, `.`, `_` and `-` as one `-`, no leading / trailing
    /// separator ("Trailhead Android" → "trailhead-android").
    static func projectPath(_ name: String) -> String {
        var path = ""
        var lastWasDash = false
        for character in name.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber || character == "." || character == "_" || character == "-" {
                path.append(character)
                lastWasDash = character == "-"
            } else if !lastWasDash, !path.isEmpty {
                path.append("-")
                lastWasDash = true
            }
        }
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "-._"))
        return trimmed.isEmpty ? "fork" : trimmed
    }
}

// MARK: - Wire types

struct GitLabNotificationLevelBody: Encodable {
    let level: String
}

struct GitLabForkBody: Encodable {
    let namespacePath: String?
    let name: String?
    let path: String?
    let branches: String?

    enum CodingKeys: String, CodingKey {
        case name, path, branches
        case namespacePath = "namespace_path"
    }
}

struct GitLabGroup: Decodable {
    let id: Int
    let fullPath: String

    enum CodingKeys: String, CodingKey {
        case id
        case fullPath = "full_path"
    }
}

/// A project with its `import_status` (a fork being created).
struct GitLabForkedProject: Decodable {
    let project: GitLabProject
    let importStatus: String?

    enum CodingKeys: String, CodingKey {
        case importStatus = "import_status"
    }

    init(from decoder: Decoder) throws {
        project = try GitLabProject(from: decoder)
        importStatus = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .importStatus)
    }
}
