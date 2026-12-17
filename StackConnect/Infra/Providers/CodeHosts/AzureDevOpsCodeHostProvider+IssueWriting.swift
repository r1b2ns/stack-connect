import Foundation

/// Azure DevOps REST 7.1 work item writes (plan
/// `code-repositories-and-feed.md`, phase 5): create
/// (`POST {project}/_apis/wit/workitems/$<Type>`), edit, close and reopen
/// (`PATCH {project}/_apis/wit/workitems/{id}`), both a JSON Patch
/// (`application/json-patch+json`), and comment
/// (`POST {project}/_apis/wit/workItems/{id}/comments`, preview).
///
/// Closing moves the work item to its type's first state of the
/// `Completed` category ("Closed" on Agile / CMMI, "Done" on Scrum /
/// Basic), reopening to the first `Proposed` one ("New", "To Do"), read
/// from `wit/workitemtypes/{type}/states`. The description and comments
/// are HTML: plain text is sent escaped with `<br>` line breaks. Tags are
/// free text (`System.Tags`, `; `-separated): none are offered.
///
/// A write takes "Work Items: Read & write"; a token without it gets 401 /
/// 403, read as `.missingScope`.
extension AzureDevOpsCodeHostProvider: CodeIssueWriting {

    /// The type a draft without one creates.
    static let defaultWorkItemType = "Bug"
    /// The types the new work item form offers.
    static let workItemTypes = ["Bug", "User Story", "Task", "Feature"]

    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue {
        let type = draft.workItemType ?? Self.defaultWorkItemType
        var operations = [AzureJSONPatchOperation.add("/fields/System.Title", draft.title)]
        if !draft.body.isEmpty {
            operations.append(.add("/fields/System.Description", CodeHTMLText.html(fromPlainText: draft.body)))
        }
        if !draft.labels.isEmpty {
            operations.append(.add("/fields/System.Tags", draft.labels.joined(separator: "; ")))
        }
        if let assignee = draft.assignees.first {
            operations.append(.add("/fields/System.AssignedTo", assignee))
        }
        let path = projectPath(repository) + "/_apis/wit/workitems/" + CodeHostHTTPClient.segment("$" + type)
        let data = try await workItemWrite(.post, try url(path, query: [("api-version", Self.apiVersion)]), body: operations)
        return Self.map(try CodeHostHTTPClient.decode(AzureWorkItem.self, from: data), repository: repository)
    }

    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue {
        var operations: [AzureJSONPatchOperation] = []
        if let title = edit.title {
            operations.append(.add("/fields/System.Title", title))
        }
        if let body = edit.body {
            operations.append(.add("/fields/System.Description", CodeHTMLText.html(fromPlainText: body)))
        }
        if let labels = edit.labels {
            operations.append(.add("/fields/System.Tags", labels.joined(separator: "; ")))
        }
        if let assignees = edit.assignees {
            operations.append(.add("/fields/System.AssignedTo", assignees.first ?? ""))
        }
        if let state = edit.state {
            operations.append(.add("/fields/System.State", try await processState(state, number: number, in: repository)))
        }
        let path = projectPath(repository) + "/_apis/wit/workitems/\(number)"
        let data = try await workItemWrite(.patch, try url(path, query: [("api-version", Self.apiVersion)]), body: operations)
        return Self.map(try CodeHostHTTPClient.decode(AzureWorkItem.self, from: data), repository: repository)
    }

    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment {
        let path = projectPath(repository) + "/_apis/wit/workItems/\(number)/comments"
        let data = try await workItemWrite(.post, try url(path, query: [("api-version", "\(Self.apiVersion)-preview.4")]),
                                           body: AzureWorkItemCommentBody(text: CodeHTMLText.html(fromPlainText: body)),
                                           contentType: "application/json")
        let comment = try CodeHostHTTPClient.decode(AzureWorkItemComments.Comment.self, from: data)
        return CodeIssueComment(id: String(comment.id), author: comment.createdBy?.displayName,
                                body: CodeHTMLText.plainText(comment.text) ?? body, createdAt: CodeHostDate.parse(comment.createdDate),
                                webURL: Self.workItemWebURL(number, repository: repository))
    }

    func issueLabels(in repository: CodeRepository) async throws -> [CodeLabel] {
        []
    }

    // MARK: - Process states

    /// The state `state` means for work item `number`'s type: the first of
    /// the `Completed` (closed) or `Proposed` (open) category; the usual
    /// names when the states can't be read.
    func processState(_ state: CodeIssueState, number: Int, in repository: CodeRepository) async throws -> String {
        let fallback = state == .closed ? "Closed" : "New"
        let itemPath = projectPath(repository) + "/_apis/wit/workitems/\(number)"
        let (itemData, itemResponse) = try await client.get(try url(itemPath, query: [
            ("fields", "System.WorkItemType"), ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(itemData, response: itemResponse)
        guard let type = try CodeHostHTTPClient.decode(AzureWorkItem.self, from: itemData).fields.workItemType else { return fallback }
        let statesPath = projectPath(repository) + "/_apis/wit/workitemtypes/\(CodeHostHTTPClient.segment(type))/states"
        do {
            let (data, response) = try await client.get(try url(statesPath, query: [("api-version", Self.apiVersion)]))
            try Self.requireJSON(data, response: response)
            let states = try CodeHostHTTPClient.decode(AzureList<AzureWorkItemState>.self, from: data).value
            return Self.state(state, among: states) ?? fallback
        } catch let error as CodeHostError where error == .invalidToken {
            throw error
        } catch {
            Log.print.notice("[AzureDevOps] Work item states unread: \(CodeHostError.from(error).category, privacy: .public)")
            return fallback
        }
    }

    /// The first state of `state`'s category among `states`.
    static func state(_ state: CodeIssueState, among states: [AzureWorkItemState]) -> String? {
        let category = state == .closed ? "Completed" : "Proposed"
        return states.first { $0.category?.caseInsensitiveCompare(category) == .orderedSame }?.name
    }

    /// A work item write whose 401 means a token without the write scope.
    private func workItemWrite(_ method: CodeHostHTTPClient.WriteMethod, _ url: URL, body: some Encodable,
                               contentType: String = "application/json-patch+json") async throws -> Data {
        do {
            let (data, response) = try await client.write(method, url, body: body, contentType: contentType)
            try Self.requireWriteAnswer(data, response: response)
            return data
        } catch CodeHostError.invalidToken {
            throw CodeHostError.missingScope
        }
    }
}

// MARK: - Wire types

/// One operation of a JSON Patch document (RFC 6902) as Azure DevOps reads
/// it for work items.
struct AzureJSONPatchOperation: Encodable, Equatable {
    let op: String
    let path: String
    let value: String

    static func add(_ path: String, _ value: String) -> AzureJSONPatchOperation {
        AzureJSONPatchOperation(op: "add", path: path, value: value)
    }
}

struct AzureWorkItemCommentBody: Encodable {
    let text: String
}

/// A state of a work item type (`wit/workitemtypes/{type}/states`).
struct AzureWorkItemState: Decodable {
    let name: String?
    /// "Proposed", "InProgress", "Resolved", "Completed", "Removed".
    let category: String?
}
