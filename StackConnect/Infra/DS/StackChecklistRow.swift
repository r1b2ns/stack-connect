import SwiftUI

/// One row of a checklist: `{✓ / ⚠︎ / ✕ / ?} {title / detail} {value}`.
/// Shared by the App Store pre-submit checklist, the Google Play review
/// checklist and the pull request merge sheet's readiness list. A row
/// without a mark draws no indicator (an informational row) but keeps its
/// space, so titles stay aligned.
struct StackChecklistRow: View {

    /// The indicator.
    enum Mark: Hashable {
        /// Green check.
        case done
        /// Orange triangle: needs attention.
        case attention
        /// Red cross: blocks what the list is for.
        case blocking
        /// Grey question mark: not known yet.
        case unknown
        /// Grey dash: nothing to check (neither done nor holding anything).
        case neutral

        var systemImage: String {
            switch self {
            case .done:      return "checkmark.circle.fill"
            case .attention: return "exclamationmark.triangle.fill"
            case .blocking:  return "xmark.octagon.fill"
            case .unknown:   return "questionmark.circle.fill"
            case .neutral:   return "minus.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .done:      return .green
            case .attention: return .orange
            case .blocking:  return .red
            case .unknown, .neutral: return Color(.systemGray)
            }
        }
    }

    let title: String
    var detail: String? = nil
    var value: String? = nil
    var mark: Mark? = nil
    /// VoiceOver's name of the mark; "Done" / "Needs attention" when `nil`.
    var markLabel: String? = nil
    /// The detail takes the orange of a row needing attention (the
    /// pre-submit checklists); else it stays secondary.
    var tintsAttentionDetail = false

    /// A pre-publish checklist row: satisfied (✓), not (⚠︎ with an orange
    /// detail), or informational (`nil`).
    init(title: String, detail: String? = nil, value: String? = nil, isSatisfied: Bool? = nil) {
        self.title = title
        self.detail = detail
        self.value = value
        self.mark = isSatisfied.map { $0 ? .done : .attention }
        self.tintsAttentionDetail = true
    }

    init(title: String, detail: String? = nil, value: String? = nil, mark: Mark?, markLabel: String? = nil) {
        self.title = title
        self.detail = detail
        self.value = value
        self.mark = mark
        self.markLabel = markLabel
    }

    var body: some View {
        HStack(spacing: 12) {
            if let mark {
                Image(systemName: mark.systemImage)
                    .foregroundStyle(mark.tint)
                    .frame(width: 24)
                    .accessibilityLabel(accessibilityMark(mark))
            } else {
                // Keeps titles aligned with the rows that have an indicator.
                Image(systemName: "checkmark.circle.fill")
                    .frame(width: 24)
                    .hidden()
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(tintsAttentionDetail && mark == .attention ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func accessibilityMark(_ mark: Mark) -> Text {
        if let markLabel { return Text(verbatim: markLabel) }
        return mark == .done ? Text("Done") : Text("Needs attention")
    }
}
