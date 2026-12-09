import SwiftUI

/// A short note in a tinted rounded box, outside a Form row: `{icon} {text}`.
/// For why a button is off or what it will do (the merge sheet's blocked
/// reason above Merge). The text stays `.primary` on a light wash of
/// `tint`, readable in light and dark.
struct StackNoteBox: View {

    let text: String
    var systemImage: String = "exclamationmark.circle.fill"
    var tint: Color = .orange

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    VStack(spacing: 12) {
        StackNoteBox(text: "Merging opens up once the required checks pass.")
        StackNoteBox(text: "This token only reads.", systemImage: "lock.fill", tint: .blue)
    }
    .padding()
}
