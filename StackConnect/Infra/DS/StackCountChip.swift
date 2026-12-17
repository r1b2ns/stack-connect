import SwiftUI

/// A small capsule with a store's (or a section's) icon and a count:
/// `{icon} 3`. The chips of the Accounts and Projects summaries.
struct StackCountChip: View {

    let iconName: String
    let color: Color
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .foregroundStyle(color)
            Text(verbatim: "\(count)")
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }
}

#Preview {
    HStack {
        StackCountChip(iconName: "apple.logo", color: .blue, count: 3)
        StackCountChip(iconName: "play.fill", color: .green, count: 12)
    }
}
