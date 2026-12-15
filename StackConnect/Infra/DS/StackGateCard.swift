import SwiftUI

/// A screen-sized "not yet" card in place of a screen's content: a big
/// colored icon tile, a title, a body, one full-width prominent button and a
/// foot note. For a feature that needs a step first (turn something on, add
/// a key).
///
/// ```swift
/// StackGateCard(systemImage: "key.fill", color: .gray, title: "Needs an API key",
///               message: "…", buttonTitle: "Add API Key", foot: "…") { addKey() }
/// ```
struct StackGateCard<ButtonLabel: View>: View {

    let systemImage: String
    let color: Color
    let title: String
    let message: String
    var foot: String?
    /// The button (a `StackTrackedButton` or a plain `Button`), styled here.
    @ViewBuilder let button: () -> ButtonLabel

    var body: some View {
        VStack(spacing: 12) {
            StackIconTile(systemName: systemImage, color: color, size: 56, font: .title2.weight(.bold))
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("gateCard.title")
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            button()
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            if let foot {
                Text(foot)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
