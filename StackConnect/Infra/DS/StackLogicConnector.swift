import SwiftUI

/// The connector drawn between two rules that must all apply ("and"): a
/// small capsule centered on a hairline. Use it as a list section header
/// between rule sections.
struct StackLogicConnector: View {

    let title: String

    var body: some View {
        HStack(spacing: 8) {
            buildLine()
            Text(title)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color(.tertiarySystemFill)))
            buildLine()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func buildLine() -> some View {
        Rectangle()
            .fill(Color(.separator))
            .frame(height: 1)
    }
}

#Preview {
    StackLogicConnector(title: "and")
        .padding()
}
