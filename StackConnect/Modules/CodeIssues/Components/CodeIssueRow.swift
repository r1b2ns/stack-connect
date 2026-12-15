import SwiftUI

/// One issue / work item of the Issues list (Issues board): the state icon
/// (Azure DevOps: the type's color square), the title, `#117 · author ·
/// 3 days ago · 0/5 tasks` (Azure DevOps: `Bug 4821 · Active · author`) and
/// the label capsules in each label's color. Render it as the label of a
/// button; the tap belongs to the caller.
struct CodeIssueRow: View {

    let issue: CodeIssue
    let host: CodeHostKind

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CodeIssueStateIcon(issue: issue)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(issue.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Text(verbatim: Self.meta(of: issue, host: host))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !issue.labels.isEmpty {
                    CodeIssueLabels(labels: issue.labels)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 5)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// `#117 · author · 3 days ago · 0/5 tasks`, or for a work item
    /// `Bug 4821 · Active · author · 3 days ago`.
    static func meta(of issue: CodeIssue, host: CodeHostKind) -> String {
        let when = (issue.updatedAt ?? issue.createdAt)?.formatted(.relative(presentation: .named).locale(.app))
        var parts: [String?]
        if let workItem = issue.workItem {
            parts = [CodeIssuesCopy.workItem(type: workItem.type, number: issue.number), workItem.processState,
                     issue.assignees.first ?? issue.author, when]
        } else {
            parts = ["#\(issue.number)", issue.author, when]
            if let progress = issue.taskProgress {
                parts.append(CodeIssuesCopy.tasks(progress))
            } else if let comments = issue.commentCount, comments > 0 {
                parts.append(CodeIssuesCopy.comments(comments))
            }
        }
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The state of an issue: a filled circle, green while open and purple once
/// closed (grey when closed as not planned); a work item's type color
/// square on Azure DevOps.
struct CodeIssueStateIcon: View {

    let issue: CodeIssue

    var body: some View {
        Group {
            if let workItem = issue.workItem {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Self.color(ofType: workItem.type))
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: issue.isOpen ? "smallcircle.filled.circle" : "checkmark.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Self.color(of: issue))
            }
        }
        .accessibilityLabel(issue.workItem.map { "\($0.type), \($0.processState)" } ?? CodeIssuesCopy.stateAccessibility(issue.state))
    }

    static func color(of issue: CodeIssue) -> Color {
        guard !issue.isOpen else { return .green }
        return issue.closeReason == .notPlanned ? .gray : .purple
    }

    /// Azure DevOps' own colors of the usual types.
    static func color(ofType type: String) -> Color {
        switch type.lowercased() {
        case "bug":                              return Color(red: 0.80, green: 0.16, blue: 0.24)
        case "user story", "product backlog item": return Color(red: 0.00, green: 0.61, blue: 0.80)
        case "task":                             return Color(red: 0.95, green: 0.80, blue: 0.11)
        case "feature":                          return Color(red: 0.47, green: 0.23, blue: 0.58)
        case "epic":                             return Color(red: 1.00, green: 0.48, blue: 0.00)
        default:                                 return .gray
        }
    }
}

/// The labels of an issue as capsules in each label's color (Azure DevOps
/// tags, colorless, in grey), wrapping.
struct CodeIssueLabels: View {

    let labels: [CodeLabel]

    var body: some View {
        StackFlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(labels, id: \.self) { label in
                StackCapsuleBadge(title: label.name, color: label.color)
            }
        }
    }
}

extension CodeLabel {
    /// The label's own color (`colorHex`), grey without one.
    var color: Color {
        guard let colorHex, let value = UInt32(colorHex, radix: 16) else { return .secondary }
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}
