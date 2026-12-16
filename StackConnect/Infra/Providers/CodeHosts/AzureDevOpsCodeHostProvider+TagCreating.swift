import Foundation

/// Azure DevOps REST 7.1 tag creation (Azure Repos has no releases: there a
/// "Release" is a deploy pipeline, so it never conforms to
/// `CodeReleaseCreating`).
///
/// - Lightweight tag: `POST {project}/_apis/git/repositories/{repo}/refs`
///   with `[{name: "refs/tags/NAME", oldObjectId: "0000…", newObjectId}]`.
///   The answer is 200 even when the update failed: each ref says
///   `success` and `updateStatus` (`createTagPermissionRequired`,
///   `rejectedByPolicy`… → `.blocked`; `staleOldObjectId`, the name taken →
///   `.alreadyExists`).
/// - Annotated tag: `POST …/annotatedtags?api-version=7.1-preview.1`
///   `{name, taggedObject: {objectId}, message}`.
///
/// Permissions: "Code (Read & write)" on the token (else 401 →
/// `.missingScope`) and the repository's "Create tag" permission (else 403
/// TF401027 → `.blocked`).
extension AzureDevOpsCodeHostProvider: CodeTagCreating {

    /// The old object id of a ref that doesn't exist yet.
    static let zeroObjectId = String(repeating: "0", count: 40)

    func createTag(_ draft: CodeTagDraft, in repository: CodeRepository) async throws -> CodeTag {
        let repositoryPath = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)"
        if let message = draft.message {
            let body = AzureAnnotatedTagBody(name: draft.name, taggedObject: .init(objectId: draft.commitSHA), message: message)
            _ = try await tagWrite(try url(repositoryPath + "/annotatedtags", query: [("api-version", "\(Self.apiVersion)-preview.1")]),
                                   body: body)
        } else {
            let body = [AzureRefUpdateBody(name: CodeRef.tag(draft.name).fullName, oldObjectId: Self.zeroObjectId,
                                           newObjectId: draft.commitSHA)]
            let data = try await tagWrite(try url(repositoryPath + "/refs", query: [("api-version", Self.apiVersion)]), body: body)
            try Self.checkRefUpdates(data)
        }
        let web = CodeHostWebURL.sanitized(repository.webURL)
        return CodeTag(name: draft.name, commitSHA: draft.commitSHA, date: Date(), message: draft.message,
                       webURL: web.flatMap { URL(string: "\($0.absoluteString)?version=GT\(CodeHostHTTPClient.segment(draft.name))") })
    }

    /// Throws the refusal a ref update answer carries (HTTP 200 with
    /// `success: false`).
    static func checkRefUpdates(_ data: Data) throws {
        let updates = try CodeHostHTTPClient.decode(AzureList<AzureRefUpdateResult>.self, from: data).value
        guard let failed = updates.first(where: { $0.success == false }) else { return }
        let status = failed.updateStatus ?? ""
        let message = failed.customMessage
        switch status {
        case "staleOldObjectId", "refNameConflict":
            throw CodeRefWriteError.alreadyExists
        case "createTagPermissionRequired", "writePermissionRequired", "rejectedByPolicy", "rejectedByPlugin", "locked",
             "manageNotePermissionRequired", "createBranchPermissionRequired":
            throw CodeRefWriteError.blocked(hostMessage: message)
        default:
            throw CodeRefWriteError.rejected(hostMessage: message)
        }
    }

    /// Azure DevOps' refusals of a tag write.
    static func classifyRefRefusal(status: Int, message: String?, data: Data) -> Error? {
        let text = message ?? ""
        switch status {
        case 401:
            return CodeHostError.missingScope
        case 403:
            return CodeRefWriteError.blocked(hostMessage: message)
        case 400, 409, 422:
            if text.containsAny(["already exists", "TF401035"]) { return CodeRefWriteError.alreadyExists }
            return CodeRefWriteError.rejected(hostMessage: message)
        default:
            return nil
        }
    }

    private func tagWrite(_ url: URL, body: some Encodable) async throws -> Data {
        let data = try await client.refWrite(.post, url, body: body, classify: Self.classifyRefRefusal)
        // A sign-in page instead of JSON: the token wasn't accepted.
        if !data.isEmpty, let first = String(data: data.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           first.hasPrefix("<") {
            throw CodeHostError.missingScope
        }
        return data
    }
}

// MARK: - Wire types

struct AzureRefUpdateBody: Encodable {
    let name: String
    let oldObjectId: String
    let newObjectId: String
}

struct AzureRefUpdateResult: Decodable {
    let name: String?
    let success: Bool?
    let updateStatus: String?
    let customMessage: String?
}

struct AzureAnnotatedTagBody: Encodable {
    struct TaggedObject: Encodable {
        let objectId: String
    }

    let name: String
    let taggedObject: TaggedObject
    let message: String
}
