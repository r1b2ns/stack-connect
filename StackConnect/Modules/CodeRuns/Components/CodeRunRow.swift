import SwiftUI

/// One CI run of the Runs board: `{status} {workflow #number / branch ·
/// trigger} {status · time}`. Render it as the label of a button; the tap
/// belongs to the caller.
struct CodeRunRow: View {

    let run: CodePipelineRun
    /// The host, for its merge request form in the trigger ("PR #12" or "!12").
    let host: CodeHostKind
    /// Hidden when the list is scoped to one branch (every row has it).
    var showsBranch = true

    var body: some View {
        HStack(spacing: 12) {
            StackPipelineStatusIcon(status: run.status)

            VStack(alignment: .leading, spacing: 2) {
                buildTitle()
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(run.status.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(run.status.color)
                if let date = run.startedAt {
                    Text(date.formatted(.relative(presentation: .named).locale(.app)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "UI Tests #811".
    private func buildTitle() -> Text {
        let title = Text(run.name ?? PipelineRunDetailCopy.untitled)
        guard let number = run.runNumber else { return title }
        return title + Text(verbatim: " #\(number)").fontWeight(.regular).foregroundStyle(.secondary)
    }

    /// "main · push by r1b2ns".
    private var subtitle: String? {
        let parts = [showsBranch ? run.branch : nil, CodeBrowsingCopy.trigger(of: run, host: host)].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

#Preview {
    List {
        CodeRunRow(run: CodePipelineRun(id: "1", name: "UI Tests", branch: "main", commitSHA: "efcfd1f", state: .completed,
                                        conclusion: .failed, rawStatus: "failure", startedAt: .now.addingTimeInterval(-1_500),
                                        finishedAt: nil, webURL: nil, author: "r1b2ns", runNumber: "811", trigger: .push), host: .github)
        CodeRunRow(run: CodePipelineRun(id: "2", name: "Build & Test", branch: "release/2.6.0", commitSHA: nil, state: .running,
                                        conclusion: nil, rawStatus: "in_progress", startedAt: .now.addingTimeInterval(-240),
                                        finishedAt: nil, webURL: nil, author: "mateus-r", runNumber: "812", trigger: .pullRequest,
                                        pullRequestNumber: 121), host: .github)
    }
}
