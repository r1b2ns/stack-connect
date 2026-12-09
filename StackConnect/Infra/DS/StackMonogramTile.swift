import SwiftUI

/// One or two letters in white on a colored rounded square: the icon of
/// something that has a name and a color but no image (a project). Same
/// shape as `StackIconTile` and `StackAppIcon` (`size * 0.225` corners), so
/// they line up in one list.
struct StackMonogramTile: View {

    let text: String
    let color: Color
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(text)
                    .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(size * 0.1)
            }
            .accessibilityHidden(true)
    }
}

#Preview {
    HStack {
        StackMonogramTile(text: "SC", color: .blue)
        StackMonogramTile(text: "CV", color: .green, size: 64)
        StackMonogramTile(text: "", color: .orange, size: 28)
    }
}
