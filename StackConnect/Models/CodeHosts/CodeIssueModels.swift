import Foundation

// MARK: - Labels

/// A label of an issue (GitHub, GitLab) or a tag of a work item (Azure
/// DevOps, no color). The capsule is drawn in `colorHex`.
struct CodeLabel: Hashable, Sendable {
    let name: String
    /// "30b0c7" (no `#`), lowercased; `nil` when the host gives no color
    /// (Azure DevOps tags).
    var colorHex: String?

    init(name: String, colorHex: String?) {
        self.name = name
        self.colorHex = Self.normalizedHex(colorHex)
    }

    /// "#30B0C7", "30b0c7" → "30b0c7"; anything else → `nil`.
    static func normalizedHex(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !text.isEmpty else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, text.allSatisfy(\.isHexDigit) else { return nil }
        return text
    }
}

// MARK: - Issue

enum CodeIssueState: String, Hashable, Sendable {
    case open
    case closed
}

/// Why an issue was closed, when the host says (GitHub `state_reason`).
enum CodeIssueCloseReason: String, Hashable, Sendable {
    case completed
    case notPlanned
    case duplicate
}

/// "n of m tasks": the Markdown task list items (`- [ ]` / `- [x]`) of an
/// issue's body, or the host's own count (GitLab `task_completion_status`).
struct CodeTaskProgress: Hashable, Sendable {
    let completed: Int
    let total: Int

    var isComplete: Bool { total > 0 && completed == total }

    /// The task list items of `markdown`, outside fenced code blocks; `nil`
    /// when there are none.
    static func parse(_ markdown: String?) -> CodeTaskProgress? {
        guard let markdown, !markdown.isEmpty else { return nil }
        var completed = 0
        var total = 0
        var inFence = false
        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            guard !inFence else { continue }
            switch taskState(of: line) {
            case true?:  completed += 1; total += 1
            case false?: total += 1
            case nil:    break
            }
        }
        return total > 0 ? CodeTaskProgress(completed: completed, total: total) : nil
    }

    /// `true` for `- [x]`, `false` for `- [ ]`, `nil` for any other line.
    private static func taskState(of line: String) -> Bool? {
        for bullet in ["- ", "* ", "+ "] where line.hasPrefix(bullet) {
            let rest = line.dropFirst(bullet.count)
            if rest.hasPrefix("[ ]") { return false }
            if rest.hasPrefix("[x]") || rest.hasPrefix("[X]") { return true }
        }
        return nil
    }
}

/// The Azure DevOps fields of a work item, shown instead of GitHub's labels
/// and sub-issues layout.
struct CodeWorkItemFields: Hashable, Sendable {
    /// "Bug", "User Story", "Task", "Feature", "Epic"…
    var type: String
    /// The process state as named ("New", "Active", "Resolved", "Closed").
    var processState: String
    /// "Project\Team".
    var areaPath: String?
    /// "Project\Sprint 12".
    var iterationPath: String?
}

/// A short reference to another issue: a sub-issue (GitHub), a child work
/// item (Azure DevOps).
struct CodeIssueReference: Identifiable, Hashable, Sendable {
    let number: Int
    var title: String
    var state: CodeIssueState
    var webURL: URL?

    var id: Int { number }
}

/// An issue (GitHub, GitLab) or a work item (Azure DevOps), normalized.
/// The list reads it without `body` on Azure DevOps (fields asked only in
/// the detail); GitHub and GitLab lists carry the body (task progress).
struct CodeIssue: Identifiable, Hashable, Sendable {
    /// GitHub `number`, GitLab `iid`, Azure DevOps work item id.
    let number: Int
    var title: String
    var state: CodeIssueState
    var closeReason: CodeIssueCloseReason?
    /// A login (GitHub, GitLab) or a display name (Azure DevOps).
    var author: String?
    var labels: [CodeLabel] = []
    var assignees: [String] = []
    var createdAt: Date?
    var updatedAt: Date?
    var closedAt: Date?
    var commentCount: Int?
    /// Markdown (GitHub, GitLab) or the work item description as plain text
    /// (Azure DevOps sends HTML: `CodeHTMLText.plainText`).
    var body: String?
    /// The host's own count (GitLab, GitHub sub-issues summary aside), else
    /// parsed from `body`.
    var hostTaskProgress: CodeTaskProgress?
    var subIssues: [CodeIssueReference] = []
    /// The sub-issue counts the list carries (GitHub `sub_issues_summary`).
    var subIssueProgress: CodeTaskProgress?
    var webURL: URL?
    /// Azure DevOps only.
    var workItem: CodeWorkItemFields?

    var id: Int { number }

    var isOpen: Bool { state == .open }

    /// "0/5 tasks": the host's count, else the body's task list.
    var taskProgress: CodeTaskProgress? {
        hostTaskProgress ?? CodeTaskProgress.parse(body)
    }

    /// Whether `user` opened it (login or display name, case folded).
    func isAuthored(by user: CodeHostUser?) -> Bool {
        guard let user, let author else { return false }
        return [user.login, user.displayName].compactMap { $0 }
            .contains { $0.caseInsensitiveCompare(author) == .orderedSame }
    }

    /// Whether `user` is one of the assignees (login or display name).
    func isAssigned(to user: CodeHostUser?) -> Bool {
        guard let user else { return false }
        let names = [user.login, user.displayName].compactMap { $0 }
        return assignees.contains { assignee in names.contains { $0.caseInsensitiveCompare(assignee) == .orderedSame } }
    }
}

/// The chips of the Issues list.
enum CodeIssueFilter: String, CaseIterable, Hashable, Sendable {
    case open
    case assignedToMe
    case mine
    case closed

    /// The state the filter lists.
    var state: CodeIssueState { self == .closed ? .closed : .open }

    /// On-device check, for the fake data mode and hosts that can't filter.
    func matches(_ issue: CodeIssue, viewer: CodeHostUser?) -> Bool {
        switch self {
        case .open:         return issue.isOpen
        case .closed:       return !issue.isOpen
        case .assignedToMe: return issue.isOpen && issue.isAssigned(to: viewer)
        case .mine:         return issue.isOpen && issue.isAuthored(by: viewer)
        }
    }
}

/// A comment on an issue / work item, oldest first in the detail.
struct CodeIssueComment: Identifiable, Hashable, Sendable {
    let id: String
    var author: String?
    /// Markdown (GitHub, GitLab) or plain text (Azure DevOps HTML stripped).
    var body: String
    var createdAt: Date?
    var webURL: URL?
}

// MARK: - Writes (protocol surface, phase 5)

/// A new issue (`CodeIssueWriting.createIssue`).
struct CodeIssueDraft: Hashable, Sendable {
    var title: String
    var body: String
    var labels: [String] = []
    var assignees: [String] = []
    /// Azure DevOps only: the work item type to create ("Bug", "Task"…).
    var workItemType: String?
}

/// The fields of an issue to change; `nil` leaves a field as it is.
struct CodeIssueEdit: Hashable, Sendable {
    var title: String?
    var body: String?
    var labels: [String]?
    var assignees: [String]?
    var state: CodeIssueState?
    var closeReason: CodeIssueCloseReason?
}

// MARK: - HTML

/// Azure DevOps sends descriptions and comments as HTML: shown as plain
/// text (tags dropped, line breaks kept, a few entities decoded).
enum CodeHTMLText {

    static func plainText(_ html: String?) -> String? {
        guard var text = html, !text.isEmpty else { return nil }
        for (pattern, replacement) in [("<br\\s*/?>", "\n"), ("</(p|div|li|h[1-6])>", "\n"), ("<li[^>]*>", "- ")] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
