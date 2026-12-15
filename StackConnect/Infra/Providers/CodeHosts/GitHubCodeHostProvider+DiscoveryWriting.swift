import Foundation

/// GitHub REST v3 discovery writes (plan `code-repositories-and-feed.md`,
/// phase 4): star (`PUT` / `DELETE /user/starred/{r}`), watch (`PUT` /
/// `DELETE /repos/{r}/subscription`) and fork (`POST /repos/{r}/forks`,
/// 202: GitHub creates it asynchronously, `GET /repos/{fork}` answers once
/// it exists). Destinations: the token user, then `GET /user/orgs`.
///
/// Permissions: classic tokens need `public_repo` (public repositories) or
/// `repo`; fine-grained tokens "Starring", "Watching" and, to fork,
/// "Administration" read and write. Without them GitHub answers 403 (or
/// 404 for a fine-grained token that can't see the repository).
extension GitHubCodeHostProvider: CodeRepositoryDiscoveryWriting {

    /// 204 either way.
    func setStarred(_ starred: Bool, repository: CodeRepository) async throws {
        _ = try await client.write(starred ? .put : .delete, try url("/user/starred/\(repository.fullPath)"))
    }

    /// `PUT` with `subscribed: true` (all activity); `DELETE` goes back to
    /// "Participating and @mentions".
    func setWatching(_ watching: Bool, repository: CodeRepository) async throws {
        let subscriptionURL = try url("/repos/\(repository.fullPath)/subscription")
        if watching {
            _ = try await client.write(.put, subscriptionURL, body: GitHubSubscriptionBody(subscribed: true, ignored: false))
        } else {
            _ = try await client.write(.delete, subscriptionURL)
        }
    }

    /// The token user, then their organizations (one page of 100). GitHub
    /// refuses a fork into the account or organization that owns the
    /// repository: that one is disabled.
    func forkDestinations(for repository: CodeRepository) async throws -> [CodeForkDestination] {
        async let organizations = client.get([GitHubOrganization].self, from: try url("/user/orgs", query: [("per_page", "100")]))
        let user = try await currentUser()
        let owner = repository.namespace.lowercased()
        var destinations = [CodeForkDestination(id: user.login, name: user.login, kind: .personal,
                                                isDisabled: user.login.lowercased() == owner)]
        destinations += try await organizations.0.map { organization in
            CodeForkDestination(id: organization.login, name: organization.login, kind: .organization,
                                isDisabled: organization.login.lowercased() == owner)
        }
        return destinations
    }

    /// `POST /repos/{r}/forks` with `organization` (none: the user),
    /// `name` and `default_branch_only`. 202 with the new repository.
    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository {
        let body = GitHubForkBody(organization: namespace, name: name, defaultBranchOnly: defaultBranchOnly)
        let created = try await client.write(.post, try url("/repos/\(repository.fullPath)/forks"), body: body, as: GitHubRepository.self)
        return Self.map(created)
    }

    /// `GET /repos/{fork}`: 200 once it exists, 404 while GitHub creates it.
    func forkReadiness(of fork: CodeRepository) async throws -> CodeForkReadiness {
        do {
            let (repository, _) = try await client.get(GitHubRepository.self, from: try url("/repos/\(fork.fullPath)"))
            return .ready(Self.map(repository))
        } catch CodeHostError.notFound {
            return .creating
        }
    }
}

// MARK: - Wire types

struct GitHubSubscriptionBody: Encodable {
    let subscribed: Bool
    let ignored: Bool
}

struct GitHubForkBody: Encodable {
    let organization: String?
    let name: String?
    let defaultBranchOnly: Bool

    enum CodingKeys: String, CodingKey {
        case organization, name
        case defaultBranchOnly = "default_branch_only"
    }

    /// Leaves out what isn't set (GitHub reads `null` as a value).
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(organization, forKey: .organization)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encode(defaultBranchOnly, forKey: .defaultBranchOnly)
    }
}

struct GitHubOrganization: Decodable {
    let login: String
}
