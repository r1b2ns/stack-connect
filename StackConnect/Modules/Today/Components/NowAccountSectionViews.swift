import SwiftUI

// MARK: - Header

/// The header of one account's section inside a Now widget or its full list:
/// the account's provider icon and name (`StackAccountGroupHeader`, without
/// the count). Only drawn when a widget's items come from two accounts or
/// more.
struct NowAccountSectionHeader: View {

    let kind: NowWidgetKind
    let accountId: String
    let label: NowAccountLabel

    var body: some View {
        StackAccountGroupHeader(accountName: label.name, provider: label.provider)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("now.widget.\(kind.analyticsValue).account.\(accountId)")
    }
}

// MARK: - Sections

/// `sections` one after the other, each under its account's header (when it
/// has one). With one header-less section this is just its content.
struct NowAccountSectionsView<Item, Content: View>: View {

    let kind: NowWidgetKind
    let sections: [NowAccountSection<Item>]
    var spacing: CGFloat = 10
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(sections) { section in
                if let label = section.label, let accountId = section.accountId {
                    NowAccountSectionHeader(kind: kind, accountId: accountId, label: label)
                }
                content(section.items)
            }
        }
    }
}
