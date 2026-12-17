import Foundation

/// Azure DevOps REST 7.1 work items as issues (plan
/// `code-repositories-and-feed.md`): the list is a WIQL query of the
/// repository's project (`POST wit/wiql`, ids only, at most
/// `workItemQueryTop`) then a batch of fields (`GET wit/workitems?ids=`);
/// one work item with its children (`wit/workitems/{id}?$expand=relations`)
/// and its comments (`wit/workItems/{id}/comments`). Descriptions and
/// comments are HTML, shown as plain text. Work items belong to the project,
/// not the repository.
extension AzureDevOpsCodeHostProvider: CodeIssueReading {

    /// The states that count as closed, whatever the process (Agile, Scrum,
    /// CMMI, Basic).
    static let closedWorkItemStates = ["Closed", "Done", "Removed"]

    static let workItemListFields = [
        "System.Id", "System.Title", "System.State", "System.WorkItemType", "System.AssignedTo", "System.CreatedBy",
        "System.Tags", "System.AreaPath", "System.IterationPath", "System.CreatedDate", "System.ChangedDate",
        "Microsoft.VSTS.Common.ClosedDate", "System.CommentCount"
    ]

    /// The WIQL of `filter` in the URL's project, newest change first.
    /// Assigned to Me leaves resolved work items out (they wait for
    /// someone else to close them); Active / New / Resolved list the
    /// states of every process that mean the same
    /// (`CodeIssueFilter.activeWorkItemStates`…).
    static func workItemQuery(_ filter: CodeIssueFilter) -> String {
        func list(_ states: [String]) -> String { states.map { "'\($0)'" }.joined(separator: ", ") }
        let closed = list(closedWorkItemStates)
        var clauses = ["[System.TeamProject] = @project"]
        switch filter {
        case .open, .mine:
            clauses.append("[System.State] NOT IN (\(closed))")
        case .closed:
            clauses.append("[System.State] IN (\(closed))")
        case .assignedToMe:
            clauses.append("[System.State] NOT IN (\(list(closedWorkItemStates + ["Resolved"])))")
        case .active:
            clauses.append("[System.State] IN (\(list(CodeIssueFilter.activeWorkItemStates)))")
        case .new:
            clauses.append("[System.State] IN (\(list(CodeIssueFilter.newWorkItemStates)))")
        case .resolved:
            clauses.append("[System.State] IN (\(list(CodeIssueFilter.resolvedWorkItemStates)))")
        }
        switch filter {
        case .assignedToMe: clauses.append("[System.AssignedTo] = @Me")
        case .mine:         clauses.append("[System.CreatedBy] = @Me")
        case .open, .closed, .active, .new, .resolved: break
        }
        return "SELECT [System.Id] FROM WorkItems WHERE \(clauses.joined(separator: " AND ")) ORDER BY [System.ChangedDate] DESC"
    }

    /// The cursor is the offset in the query's ids (the query runs again
    /// for each page: it only returns ids).
    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue> {
        try await workItemRead { try await issuesPage(in: repository, filter: filter, cursor: cursor) }
    }

    private func issuesPage(in repository: CodeRepository, filter: CodeIssueFilter, cursor: String?) async throws -> CodePage<CodeIssue> {
        let ids = try await workItemIds(Self.workItemQuery(filter), project: projectPath(repository))
        let offset = min(ids.count, max(0, cursor.flatMap { Int($0) } ?? 0))
        let end = min(ids.count, offset + CodeDiscoveryLimits.pageSize)
        let pageIds = Array(ids[offset..<end])
        let items = try await workItems(ids: pageIds, project: projectPath(repository))
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let issues = pageIds.compactMap { byId[$0] }.map { Self.map($0, repository: repository) }
        return CodePage(items: issues, nextCursor: end < ids.count ? String(end) : nil)
    }

    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        try await workItemRead { try await workItemDetail(number: number, in: repository) }
    }

    private func workItemDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        let (data, response) = try await client.get(try url(projectPath(repository) + "/_apis/wit/workitems/\(number)", query: [
            ("$expand", "relations"), ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        let item = try CodeHostHTTPClient.decode(AzureWorkItem.self, from: data)
        var issue = Self.map(item, repository: repository)
        let childIds = (item.relations ?? [])
            .filter { $0.rel == "System.LinkTypes.Hierarchy-Forward" }
            .compactMap { $0.url.flatMap { URL(string: $0)?.lastPathComponent }.flatMap(Int.init) }
        if !childIds.isEmpty, let children = try? await workItems(ids: childIds, project: projectPath(repository)) {
            issue.subIssues = children.map { child in
                CodeIssueReference(number: child.id, title: child.fields.title ?? "",
                                   state: Self.isClosed(child.fields.state) ? .closed : .open,
                                   webURL: Self.workItemWebURL(child.id, repository: repository))
            }
        }
        return issue
    }

    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        try await workItemRead { try await workItemComments(number: number, in: repository) }
    }

    private func workItemComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        let (data, response) = try await client.get(try url(projectPath(repository) + "/_apis/wit/workItems/\(number)/comments", query: [
            ("order", "asc"), ("$top", "200"), ("api-version", "\(Self.apiVersion)-preview.4")
        ]))
        try Self.requireJSON(data, response: response)
        let list = try CodeHostHTTPClient.decode(AzureWorkItemComments.self, from: data)
        return (list.comments ?? []).map { comment in
            CodeIssueComment(id: String(comment.id), author: comment.createdBy?.displayName,
                             body: CodeHTMLText.plainText(comment.text) ?? "", createdAt: CodeHostDate.parse(comment.createdDate),
                             webURL: Self.workItemWebURL(number, repository: repository))
        }
    }

    // MARK: - Calls

    /// A work item read. Azure DevOps answers a token without "Work Items:
    /// Read" like a bad one (401, or the sign-in page), so "not authorized"
    /// asks the organization's projects again, the call that validated the
    /// token: still readable, the token only lacks the scope
    /// (`.missingScope`); not readable, it is expired or revoked
    /// (`.invalidToken`).
    func workItemRead<T>(_ read: () async throws -> T) async throws -> T {
        do {
            return try await read()
        } catch CodeHostError.invalidToken {
            throw await tokenStillReadsProjects() ? CodeHostError.missingScope : CodeHostError.invalidToken
        }
    }

    /// `true` when the token still reads the organization's projects (the
    /// validation call of `currentUser()`).
    func tokenStillReadsProjects() async -> Bool {
        guard let url = try? url("/_apis/projects", query: [("$top", "1"), ("api-version", Self.apiVersion)]),
              let (data, response) = try? await client.get(url) else { return false }
        return (try? Self.requireJSON(data, response: response)) != nil
    }

    /// The ids a WIQL query returns (at most `workItemQueryTop`). `project`
    /// is `/{project}` or empty for the whole organization.
    func workItemIds(_ query: String, project: String) async throws -> [Int] {
        let (data, response) = try await client.write(.post, try url(project + "/_apis/wit/wiql", query: [
            ("$top", String(CodeDiscoveryLimits.workItemQueryTop)), ("api-version", Self.apiVersion)
        ]), body: AzureWiqlBody(query: query))
        try Self.requireJSON(data, response: response)
        return try CodeHostHTTPClient.decode(AzureWiqlResult.self, from: data).workItems?.map(\.id) ?? []
    }

    /// The list fields of `ids` (batches of 200, the API's cap).
    func workItems(ids: [Int], project: String) async throws -> [AzureWorkItem] {
        guard !ids.isEmpty else { return [] }
        var items: [AzureWorkItem] = []
        for start in stride(from: 0, to: ids.count, by: 200) {
            let batch = ids[start..<min(ids.count, start + 200)]
            let (data, response) = try await client.get(try url(project + "/_apis/wit/workitems", query: [
                ("ids", batch.map(String.init).joined(separator: ",")),
                ("fields", Self.workItemListFields.joined(separator: ",")),
                ("errorPolicy", "omit"),
                ("api-version", Self.apiVersion)
            ]))
            try Self.requireJSON(data, response: response)
            items += try CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzureWorkItem>>.self, from: data).value.compactMap(\.value)
        }
        return items
    }

    // MARK: - Mapping

    static func isClosed(_ state: String?) -> Bool {
        guard let state else { return false }
        return closedWorkItemStates.contains { $0.caseInsensitiveCompare(state) == .orderedSame }
    }

    /// `https://dev.azure.com/{org}/{project}/_workitems/edit/{id}`, from the
    /// repository's page (`…/{project}/_git/{repository}`).
    static func workItemWebURL(_ id: Int, repository: CodeRepository) -> URL? {
        guard let web = CodeHostWebURL.sanitized(repository.webURL)?.absoluteString,
              let range = web.range(of: "/_git/") else { return nil }
        return URL(string: String(web[..<range.lowerBound]) + "/_workitems/edit/\(id)")
    }

    static func map(_ item: AzureWorkItem, repository: CodeRepository) -> CodeIssue {
        let fields = item.fields
        let tags = (fields.tags ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let closed = isClosed(fields.state)
        return CodeIssue(
            number: item.id,
            title: fields.title ?? "",
            state: closed ? .closed : .open,
            author: fields.createdBy?.displayName,
            labels: tags.map { CodeLabel(name: $0, colorHex: nil) },
            assignees: [fields.assignedTo?.displayName].compactMap { $0 },
            createdAt: CodeHostDate.parse(fields.createdDate),
            updatedAt: CodeHostDate.parse(fields.changedDate),
            closedAt: closed ? CodeHostDate.parse(fields.closedDate) : nil,
            commentCount: fields.commentCount,
            body: CodeHTMLText.plainText(fields.description),
            webURL: workItemWebURL(item.id, repository: repository),
            workItem: CodeWorkItemFields(type: fields.workItemType ?? "", processState: fields.state ?? "",
                                         areaPath: fields.areaPath, iterationPath: fields.iterationPath)
        )
    }
}

// MARK: - Wire types

struct AzureWiqlBody: Encodable, Sendable {
    let query: String
}

struct AzureWiqlResult: Decodable {
    struct Reference: Decodable { let id: Int }
    let workItems: [Reference]?
}

struct AzureWorkItem: Decodable {
    struct Identity: Decodable {
        let displayName: String?
        let uniqueName: String?
    }
    struct Fields: Decodable {
        let title: String?
        let state: String?
        let workItemType: String?
        let assignedTo: Identity?
        let createdBy: Identity?
        let tags: String?
        let areaPath: String?
        let iterationPath: String?
        let createdDate: String?
        let changedDate: String?
        let closedDate: String?
        let commentCount: Int?
        let description: String?

        enum CodingKeys: String, CodingKey {
            case title = "System.Title"
            case state = "System.State"
            case workItemType = "System.WorkItemType"
            case assignedTo = "System.AssignedTo"
            case createdBy = "System.CreatedBy"
            case tags = "System.Tags"
            case areaPath = "System.AreaPath"
            case iterationPath = "System.IterationPath"
            case createdDate = "System.CreatedDate"
            case changedDate = "System.ChangedDate"
            case closedDate = "Microsoft.VSTS.Common.ClosedDate"
            case commentCount = "System.CommentCount"
            case description = "System.Description"
        }
    }
    struct Relation: Decodable {
        let rel: String?
        let url: String?
    }

    let id: Int
    let fields: Fields
    let relations: [Relation]?
}

struct AzureWorkItemComments: Decodable {
    struct Comment: Decodable {
        struct Identity: Decodable { let displayName: String? }
        let id: Int
        let text: String?
        let createdBy: Identity?
        let createdDate: String?
    }
    let comments: [Comment]?
}
