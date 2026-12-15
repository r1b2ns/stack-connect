import SwiftUI

/// One button of a row of equal tiles (the repository home's Star / Watch /
/// Fork / Project): a symbol over a short title, tinted, on the grouped
/// cell background, 56 pt high. A spinner replaces the symbol while busy.
/// Put several in an `HStack(spacing: 8)` inside a clear list row; give
/// each `.buttonStyle(.plain)` so a row of them doesn't tap as one.
struct StackActionTileLabel: View {

    let title: String
    let systemImage: String
    var tint: Color = .accentColor
    var isBusy = false

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: systemImage)
                        .font(.body.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 22)
            Text(title)
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.horizontal, 4)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

#Preview {
    HStack(spacing: 8) {
        StackActionTileLabel(title: "Starred", systemImage: "star.fill", tint: .orange)
        StackActionTileLabel(title: "Watch", systemImage: "eye")
        StackActionTileLabel(title: "Fork · 14", systemImage: "arrow.triangle.branch", isBusy: true)
        StackActionTileLabel(title: "In Project", systemImage: "square.stack.3d.up", tint: .green)
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
