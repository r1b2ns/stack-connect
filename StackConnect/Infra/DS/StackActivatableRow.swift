import SwiftUI

/// A list row for something that is either active or deactivated: a title
/// (monospaced for codes), up to a few secondary lines, and a trailing
/// "Active" / "Inactive" tag (`StackToneBadge`). A deactivated item reads
/// dimmed. Shared by the subscription offer code screens: offers, custom
/// codes and one-time-use batches.
struct StackActivatableRow: View {

    let title: String
    /// Secondary lines under the title, in order; empty strings are skipped.
    var details: [String] = []
    let isActive: Bool
    /// Draws the title in a monospaced font (a code people type).
    var isMonospaced = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(isMonospaced ? .body.monospaced().weight(.semibold) : .body)
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(2)
                ForEach(visibleDetails, id: \.self) { line in
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            StackToneBadge(title: Self.stateTitle(isActive: isActive), tone: isActive ? .positive : .neutral)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var visibleDetails: [String] {
        details.filter { !$0.isEmpty }
    }

    /// "Active" or "Inactive".
    static func stateTitle(isActive: Bool) -> String {
        isActive
            ? String(localized: "Active", comment: "Badge of an offer, custom code or code batch that can still be redeemed.")
            : String(localized: "Inactive", comment: "Badge of an offer, custom code or code batch that was deactivated.")
    }
}

#Preview {
    List {
        StackActivatableRow(title: "Friends and Family", details: ["Free · 1 Month", "New Subscribers"], isActive: true)
        StackActivatableRow(title: "WELCOME2027", details: ["Up to 10 redemptions"], isActive: true, isMonospaced: true)
        StackActivatableRow(title: "500 codes", details: ["Expires Jan 31, 2027"], isActive: false)
    }
}
