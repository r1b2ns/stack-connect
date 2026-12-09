import SwiftUI

/// What a commit row knows of the commit's CI.
enum CodeCommitCIState: Hashable {
    /// Not looked up yet, or the lookup failed: no mark.
    case unknown
    /// Looked up, no run: a dash.
    case none
    case status(CodePipelineStatus)
}

/// One commit (Commits board, repository home's recent commits):
/// `{author initials} {title / sha · author · time} {CI mark}`. Render it as
/// the label of a button; the tap belongs to the caller.
struct CodeCommitRow: View {

    let commit: CodeCommit
    let ci: CodeCommitCIState
    /// "18:42", "3 hours ago": the caller picks the format.
    let time: String?

    var body: some View {
        HStack(spacing: 12) {
            StackAvatar(initials: Self.initials(of: commit.author), tint: Self.tint(of: commit.author), size: 30,
                        placeholderSymbol: "person.fill")

            VStack(alignment: .leading, spacing: 2) {
                Text(commit.title)
                    .font(.subheadline)
                    .lineLimit(2)
                buildMeta()
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            // The separator starts under the title, not under the avatar.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Spacer(minLength: 8)

            switch ci {
            case .unknown:
                EmptyView()
            case .none:
                StackPipelineStatusIcon(status: nil)
            case .status(let status):
                StackPipelineStatusIcon(status: status)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "7c1e9a2 · r1b2ns · 30 min ago", the SHA in monospace.
    private func buildMeta() -> Text {
        var text = Text(verbatim: Self.shortSHA(commit.sha)).monospaced()
        for part in [commit.author, time].compactMap({ $0 }) where !part.isEmpty {
            text = text + Text(verbatim: " · \(part)")
        }
        return text
    }

    // MARK: - Formatting

    /// The first 7 characters, as every host shows a commit.
    static func shortSHA(_ sha: String) -> String {
        String(sha.prefix(7))
    }

    /// "RM" for "Rubens Machion", "R1" for "r1b2ns"; empty without an author.
    static func initials(of author: String?) -> String {
        guard let author, !author.isEmpty else { return "" }
        return ProjectModel.initials(of: author)
    }

    private static let palette: [Color] = [.blue, .purple, .teal, .orange, .pink, .indigo, .green, .brown]

    /// The same colour for the same author on every launch (not
    /// `hashValue`, which is seeded per process).
    static func tint(of author: String?) -> Color {
        guard let author, !author.isEmpty else { return .gray }
        let sum = author.lowercased().unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }
}

/// A commit row as a button: the one place a commit tap is handled, on the
/// repository home and on Commits. Opens the commit on its host until the
/// commit detail exists (plan `code-navigation.md`, phase 3), which pushes
/// it with `repository` and `account` instead.
struct CodeCommitButton: View {

    let commit: CodeCommit
    let repository: CodeRepository
    let account: AccountModel
    let ci: CodeCommitCIState
    let time: String?
    /// The screen the tap is reported on.
    let screen: AnalyticsScreen

    @Environment(\.openURL) private var openURL

    var body: some View {
        StackTrackedButton(.codeCommit, on: screen) {
            if let url = CodeHostWebURL.sanitized(commit.webURL) { openURL(url) }
        } label: {
            CodeCommitRow(commit: commit, ci: ci, time: time)
        }
        .foregroundStyle(.primary)
        .disabled(CodeHostWebURL.sanitized(commit.webURL) == nil)
    }
}
