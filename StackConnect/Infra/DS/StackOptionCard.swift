import SwiftUI

/// One option of a "pick how to continue" choice, as a card:
/// `{icon tile} {title / message / fact} {chevron}`.
///
/// Render it as the `label` of a `Button` in a `Form` section. Every option
/// gets the same card, the same tile and the same title font: none is made
/// bigger or tinted, and none gets a "Recommended" badge. An option the
/// chooser puts first can add a plain `fact` line (such as "About 1 minute").
/// The tap and its tracking belong to the caller. Used by the account
/// wizard's Method step.
struct StackOptionCard: View {

    let systemImage: String
    var tint: Color = .accentColor
    let title: String
    let message: String
    /// A short plain fact under the message, e.g. "About 1 minute".
    var fact: String? = nil

    @ScaledMetric(relativeTo: .headline) private var tileSize: CGFloat = 40

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            StackIconTile(
                systemName: systemImage,
                color: tint,
                size: tileSize,
                font: .title3
            )
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let fact {
                    buildFact(fact)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The clock right next to the text, on its first line, and the text
    /// using the column's full width. A plain `HStack`, not a `Label`: inside
    /// a `Form` a `Label` puts its icon in the list's wide icon column and
    /// squeezes the text.
    private func buildFact(_ fact: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "clock")
                .accessibilityHidden(true)
            Text(fact)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.footnote)
        .fontWeight(.semibold)
        .foregroundStyle(tint)
        .padding(.top, 2)
    }
}

#Preview {
    Form {
        Section {
            Button {} label: {
                StackOptionCard(systemImage: "envelope.fill", tint: .blue, title: "Email and Password",
                                message: "Sign in with your App Store Connect email and password.",
                                fact: "About 1 minute · No computer needed")
            }
        }
        Section {
            Button {} label: {
                StackOptionCard(systemImage: "person.2.fill", tint: .blue, title: "Team API Key",
                                message: "Add an App Store Connect API key: its .p8 file, Key ID and Issuer ID.")
            }
        } header: {
            Text("API Key")
        }
    }
}
