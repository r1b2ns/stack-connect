import SwiftUI

/// A small tinted tag whose text keeps at least a 4.5:1 contrast on its tint
/// in light and dark (`StackDiffPalette`), unlike `StackCapsuleBadge`, which
/// takes any color. For states that matter beside a title: a version's
/// "Current" or "Forced", what a change did (`StackChangeBadge`).
struct StackToneBadge: View {

    enum Tone {
        case positive
        case negative
        case attention
        case info
        case neutral
    }

    let title: String
    let tone: Tone

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var foreground: Color {
        switch tone {
        case .positive: return StackDiffPalette.addedText
        case .negative: return StackDiffPalette.removedText
        case .attention: return StackDiffPalette.changedText
        case .info: return StackDiffPalette.hunkText
        case .neutral: return .primary
        }
    }

    private var background: Color {
        switch tone {
        case .positive: return StackDiffPalette.addedBackground
        case .negative: return StackDiffPalette.removedBackground
        case .attention: return StackDiffPalette.changedBackground
        case .info: return StackDiffPalette.hunkBackground
        case .neutral: return Color(.tertiarySystemFill)
        }
    }
}

#Preview {
    HStack {
        StackToneBadge(title: "Current", tone: .positive)
        StackToneBadge(title: "Removed", tone: .negative)
        StackToneBadge(title: "Forced", tone: .attention)
        StackToneBadge(title: "Rollback to #43", tone: .info)
        StackToneBadge(title: "Formatting only", tone: .neutral)
    }
}
