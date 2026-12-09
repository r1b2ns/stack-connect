import SwiftUI

/// One branch or tag of a list (Branches, Tags): `{CI dot} {[icon] name
/// [badges] / meta} {accessory} {✓ when selected}`. Render it as the label of
/// a button; the tap belongs to the caller. `CodeBranchRow` and `CodeTagRow`
/// fill it.
struct CodeRefRow<Badges: View, Accessory: View>: View {

    let name: String
    /// Shown before the name (the tag icon); `nil` for none.
    var nameIcon: String?
    let ci: CodeCommitCIState
    /// "author · 2 days ago", "Commit title · 3 days ago".
    let meta: String?
    let isSelected: Bool
    @ViewBuilder var badges: () -> Badges
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            buildDot()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let nameIcon {
                        Image(systemName: nameIcon)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    badges()
                }
                if let meta {
                    Text(verbatim: meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            // The separator starts under the name, not under the dot.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Spacer(minLength: 8)

            accessory()

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The tip's CI; an empty slot of the same width while unknown, so the
    /// names line up.
    @ViewBuilder
    private func buildDot() -> some View {
        switch ci {
        case .unknown:
            Color.clear.frame(width: 10, height: 10).accessibilityHidden(true)
        case .none:
            StackPipelineStatusIcon(status: nil, style: .dot)
        case .status(let status):
            StackPipelineStatusIcon(status: status, style: .dot)
        }
    }
}
