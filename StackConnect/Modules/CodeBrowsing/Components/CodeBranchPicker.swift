import SwiftUI

/// "From: main e81c2d4 ›" in a Form: the chosen branch and its tip's short
/// SHA, pushing `CodeBranchPickerList` inside the sheet's navigation stack.
/// Shared by New Tag and the New Release wizard.
struct CodeBranchPickerRow: View {

    let title: String
    let branches: [CodeBranch]
    let selection: String
    var identifier = "codeBranchPicker.row"
    let onSelect: (String) -> Void

    private var sha: String? { branches.first { $0.name == selection }?.commitSHA }

    var body: some View {
        NavigationLink {
            CodeBranchPickerList(branches: branches, selection: selection, onSelect: onSelect)
        } label: {
            LabeledContent {
                HStack(spacing: 8) {
                    Text(verbatim: selection)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let sha {
                        Text(verbatim: String(sha.prefix(7)))
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            } label: {
                Text(title)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(branches.isEmpty)
        .accessibilityIdentifier(identifier)
    }
}

/// The branches to pick from (default first), searchable; a tap picks and
/// goes back.
struct CodeBranchPickerList: View {

    let branches: [CodeBranch]
    let selection: String
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var visible: [CodeBranch] {
        guard StackSearch.isActive(query) else { return branches }
        return StackSearch.filter(branches, query: query) { [$0.name, $0.lastCommitTitle] }
    }

    var body: some View {
        List {
            if visible.isEmpty {
                if StackSearch.isActive(query) {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                } else {
                    Text(CodeBrowsingCopy.noBranches)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(visible) { branch in
                Button {
                    onSelect(branch.name)
                    dismiss()
                } label: {
                    CodeRefRow(name: branch.name, ci: .unknown, meta: branch.lastCommitTitle,
                               isSelected: branch.name == selection) {
                        if branch.isDefault {
                            StackCapsuleBadge(title: CodeBrowsingCopy.defaultBadge, color: .blue)
                        }
                    } accessory: {
                        if let sha = branch.commitSHA {
                            Text(verbatim: String(sha.prefix(7)))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("codeBranchPicker.\(branch.name)")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: CodeBrowsingCopy.searchBranches)
        .navigationTitle(CodeReleaseCreationCopy.branch)
        .navigationBarTitleDisplayMode(.inline)
    }
}
