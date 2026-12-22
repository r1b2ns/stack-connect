import SwiftUI
import UIKit

// MARK: - Palette

/// The colours of a diff (code navigation's commit detail and diff viewer):
/// added / removed text and line backgrounds and hunk headers, tuned for
/// light AND dark mode so the code on top (`.primary`) and the +/− counts
/// keep at least a 4.5:1 contrast.
enum StackDiffPalette {

    /// "+38", a "+" sign: dark green / light green.
    static let addedText = dynamic(light: 0x0B7A43, dark: 0x6FDC9A)
    /// "−11", a "−" sign: dark red / light red.
    static let removedText = dynamic(light: 0xB42318, dark: 0xFF9089)
    /// An added line's background.
    static let addedBackground = dynamic(light: 0xE3F4EA, dark: 0x173524)
    /// A removed line's background.
    static let removedBackground = dynamic(light: 0xFDECEC, dark: 0x3F1C1B)
    /// "@@ -41,12 +41,20 @@": text and background.
    static let hunkText = dynamic(light: 0x0B3D7A, dark: 0xA9C9FF)
    static let hunkBackground = dynamic(light: 0xE5F0FF, dark: 0x172840)
    /// Something changed in place (neither added nor removed): text and
    /// background.
    static let changedText = dynamic(light: 0x8A4B00, dark: 0xFFC27A)
    static let changedBackground = dynamic(light: 0xFFF1DB, dark: 0x3D2A10)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            UIColor(rgb: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: 1)
    }
}

// MARK: - Line counts

/// "+38 −11": lines added and removed, bold, in the diff colours. VoiceOver
/// reads "Lines added: 38, removed: 11".
struct StackLineCounts: View {

    let additions: Int
    let deletions: Int
    var font: Font = .caption.weight(.semibold)

    var body: some View {
        (Text(verbatim: "+\(additions)").foregroundStyle(StackDiffPalette.addedText)
            + Text(verbatim: " \u{2212}\(deletions)").foregroundStyle(StackDiffPalette.removedText))
            .font(font)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .accessibilityLabel(Self.accessibilityText(additions: additions, deletions: deletions))
    }

    static func accessibilityText(additions: Int, deletions: Int) -> String {
        String(localized: "code.lines.accessibility", defaultValue: "Lines added: \(additions), removed: \(deletions)",
               comment: "VoiceOver for “+38 −11” (a file or a commit). Arguments: lines added, lines removed.")
    }
}

// MARK: - Change kind badge

/// The letter of how a commit changed a file (A / M / D / R, git's own, the
/// same in every language) in a small tinted square. VoiceOver reads the
/// kind ("Added").
struct StackFileChangeBadge: View {

    let kind: CodeFileChangeKind

    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 20

    var body: some View {
        Text(verbatim: kind.letter)
            .font(.caption2.weight(.bold))
            .foregroundStyle(foreground)
            .frame(width: size, height: size)
            .background(background, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityLabel(kind.title)
    }

    private var foreground: Color {
        switch kind {
        case .added:    return StackDiffPalette.addedText
        case .deleted:  return StackDiffPalette.removedText
        case .modified: return .orange
        case .renamed:  return .blue
        }
    }

    private var background: Color {
        switch kind {
        case .added:    return StackDiffPalette.addedBackground
        case .deleted:  return StackDiffPalette.removedBackground
        case .modified: return Color.orange.opacity(0.15)
        case .renamed:  return Color.blue.opacity(0.15)
        }
    }
}

extension CodeFileChangeKind {

    /// What VoiceOver reads for the letter.
    var title: String {
        switch self {
        case .added:
            return String(localized: "code.file.kind.added", defaultValue: "Added",
                          comment: "Commit detail, VoiceOver: the file was added by the commit (the “A” badge).")
        case .modified:
            return String(localized: "code.file.kind.modified", defaultValue: "Modified",
                          comment: "Commit detail, VoiceOver: the file was changed by the commit (the “M” badge).")
        case .deleted:
            return String(localized: "code.file.kind.deleted", defaultValue: "Deleted",
                          comment: "Commit detail, VoiceOver: the file was deleted by the commit (the “D” badge).")
        case .renamed:
            return String(localized: "code.file.kind.renamed", defaultValue: "Renamed",
                          comment: "Commit detail, VoiceOver: the file was renamed by the commit (the “R” badge).")
        }
    }
}

// MARK: - Chip

/// A small grey tag with an optional glyph: "⎇ feature/projects",
/// "parent 5b0d3f1". Not a button.
struct StackChip: View {

    let title: String
    var systemImage: String?
    var isMonospaced = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(verbatim: title)
                .lineLimit(1)
                .truncationMode(.middle)
                .fontDesign(isMonospaced ? .monospaced : .default)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 12) {
        StackLineCounts(additions: 38, deletions: 11)
        HStack {
            ForEach([CodeFileChangeKind.added, .modified, .deleted, .renamed], id: \.self) { StackFileChangeBadge(kind: $0) }
        }
        HStack {
            StackChip(title: "feature/projects", systemImage: "arrow.triangle.branch")
            StackChip(title: "parent 5b0d3f1", isMonospaced: true)
        }
    }
    .padding()
}

// MARK: - Copy pill

/// `{value} ⧉` in a grey pill that copies on tap and shows `copiedTitle`
/// with a checkmark while `isCopied` (a commit's short SHA). The copy and
/// the timing belong to the caller (its view model).
struct StackCopyPillButton: View {

    let value: String
    let copiedTitle: String
    let isCopied: Bool
    /// What VoiceOver announces ("Copy Commit SHA"); the value follows.
    let accessibilityLabel: String
    /// One line, cut in the middle when it doesn't fit (a long branch
    /// name); `false` keeps the text as it is (a short SHA).
    var truncatesMiddle = false
    let action: () -> Void

    init(value: String, copiedTitle: String, isCopied: Bool, accessibilityLabel: String,
         truncatesMiddle: Bool = false, action: @escaping () -> Void) {
        self.value = value
        self.copiedTitle = copiedTitle
        self.isCopied = isCopied
        self.accessibilityLabel = accessibilityLabel
        self.truncatesMiddle = truncatesMiddle
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: isCopied ? copiedTitle : value)
                    .fontDesign(isCopied ? .default : .monospaced)
                    .lineLimit(truncatesMiddle ? 1 : nil)
                    .truncationMode(truncatesMiddle ? .middle : .tail)
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(isCopied ? StackDiffPalette.addedText : Color.accentColor)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .animation(.default, value: isCopied)
        }
        .buttonStyle(.borderless)
        .hoverEffect(.highlight)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isCopied ? copiedTitle : value)
    }
}
