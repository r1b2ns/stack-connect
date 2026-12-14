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
    nonisolated static func shortSHA(_ sha: String) -> String {
        String(sha.prefix(7))
    }

    /// "RM" for "Rubens Machion", "R1" for "r1b2ns"; empty without an author.
    static func initials(of author: String?) -> String {
        guard let author, !author.isEmpty else { return "" }
        let words = author.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
        let letters: String
        if words.count >= 2 {
            letters = words.prefix(2).compactMap(\.first).map(String.init).joined()
        } else if let word = words.first {
            letters = String(word.prefix(2))
        } else {
            letters = ""
        }
        return letters.uppercased()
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
/// repository home and on Commits. With `codeBrowsing` ON it pushes the
/// commit detail (with `branch`, the branch the row was listed under); OFF
/// it opens the commit on its host, as before (`CodeCommitTapAction`).
struct CodeCommitButton: View {

    let commit: CodeCommit
    let repository: CodeRepository
    let account: AccountModel
    /// The branch the commit is listed under, when known.
    let branch: String?
    let ci: CodeCommitCIState
    let time: String?
    /// The screen the tap is reported on.
    let screen: AnalyticsScreen
    var featureFlags: FeatureFlags = .shared

    /// Redraws the row when a flag changes (`codeBrowsing`: in-app detail or web).
    @ObservedObject private var featureFlagsStore = FeatureFlagsStore.shared
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.openURL) private var openURL

    private var action: CodeCommitTapAction {
        CodeCommitTapAction(commit: commit, featureFlags: featureFlags)
    }

    var body: some View {
        StackTrackedButton(.codeCommit, on: screen) {
            switch action {
            case .detail:
                coordinator.navigateToCodeCommitDetail(commit: commit, repository: repository, account: account, branch: branch)
            case .web(let url):
                openURL(url)
            case .none:
                break
            }
        } label: {
            CodeCommitRow(commit: commit, ci: ci, time: time)
        }
        .foregroundStyle(.primary)
        .disabled(action == .none)
        .accessibilityIdentifier("codeCommit.row")
    }
}
