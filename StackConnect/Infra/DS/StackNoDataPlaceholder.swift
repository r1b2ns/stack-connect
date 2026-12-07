import SwiftUI

/// The empty state inside a card or chart: one secondary line, centered in a
/// fixed height so the card keeps its size whether or not it has data.
struct StackNoDataPlaceholder: View {

    var message = String(localized: "No data available")
    var height: CGFloat = 80

    var body: some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .center)
    }
}

#Preview {
    StackNoDataPlaceholder()
}
