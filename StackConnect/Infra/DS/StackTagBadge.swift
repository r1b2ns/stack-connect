import SwiftUI

/// A small solid tag: white semibold text on `color`, slightly rounded (a
/// store's name next to an app).
struct StackTagBadge: View {

    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color, in: RoundedRectangle(cornerRadius: 6))
    }
}
