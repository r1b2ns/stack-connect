import SwiftUI

/// One tag (Tags): `{CI dot} {🏷 name [Release] / commit title · 3 days ago}
/// {✓ when selected}`, the short SHA when the commit's title isn't known.
/// Render it as the label of a button; the tap belongs to the caller.
struct CodeTagRow: View {

    let tag: CodeTag
    let ci: CodeCommitCIState
    let isSelected: Bool

    var body: some View {
        CodeRefRow(name: tag.name, nameIcon: "tag", ci: ci, meta: Self.meta(of: tag), isSelected: isSelected) {
            if tag.hasRelease == true {
                StackCapsuleBadge(title: CodeBrowsingCopy.releaseBadge, color: .green)
            }
        } accessory: {
            EmptyView()
        }
    }

    /// "fix: crash · 3 days ago", "a1b2c3d · 3 days ago", "a1b2c3d", or
    /// what the host gave of it.
    static func meta(of tag: CodeTag) -> String? {
        let title = tag.commitTitle.flatMap { $0.isEmpty ? nil : $0 } ?? tag.commitSHA.map(CodeCommitRow.shortSHA)
        let parts = [title, tag.date?.formatted(.relative(presentation: .named).locale(.app))].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
