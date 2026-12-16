import SwiftUI

/// "Receiving alerts": the first group of a Settings › Push list screen
/// (App Store Connect, Google Play, GitHub, GitLab, Azure DevOps), with every
/// item whose alerts are on. The items not receiving alerts follow under
/// their account's header. The caller hides it when nothing is on.
struct StackReceivingAlertsSection<Content: View>: View {

    /// UI test hook of the header.
    static var accessibilityIdentifier: String { "pushSettings.receivingAlerts" }

    @ViewBuilder let content: () -> Content

    var body: some View {
        Section {
            content()
        } header: {
            Text(Self.title)
                .accessibilityIdentifier(Self.accessibilityIdentifier)
        }
    }

    static var title: String {
        String(localized: "Receiving alerts",
               comment: "Settings › Push › App Store Connect, Google Play, GitHub, GitLab or Azure DevOps: header of the group of apps, accounts or repositories whose alerts are on.")
    }
}

/// The account (team, organization) an item of "Receiving alerts" belongs
/// to: the group mixes every account's items, so each one says whose it is.
/// A caption under the item's title, or a row of its own above an item made
/// of several rows (a Google Play account).
struct StackReceivingAlertsOwnerLabel: View {

    let name: String

    var body: some View {
        Label(name, systemImage: "person.crop.square")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .accessibilityLabel(name)
    }
}
