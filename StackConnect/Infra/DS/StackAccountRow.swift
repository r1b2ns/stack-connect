import SwiftUI

// MARK: - Account row

/// One account in the unified accounts lists (Home › Accounts, Settings ›
/// Accounts): `{store tile} {name / connection · role} ——— [imported] [status] {chevron}`.
/// Render it as the `label` of a button; the tap belongs to the caller.
struct StackAccountRow: View {

    let account: AccountModel
    /// `nil` when the account has no issue (connected): no chip then.
    var status: AccountStatus?
    var showsChevron = true

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: account.providerType.iconName, color: account.providerType.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if account.origin == .imported {
                StackCapsuleBadge(title: String(localized: "imported"), color: .yellow)
            }

            if let status {
                StackAccountStatusBadge(status: status)
            }

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    /// "API Key · Admin", "Google Account", ...
    private var subtitle: String {
        [account.connection.title, account.displayedRole?.displayName]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

// MARK: - Group header

/// The header of one store's section: its name and the account count (or,
/// with `countText`, any count: a project's sections count items). With
/// `onToggle` the name is a button with a chevron that expands or collapses
/// the section, as in Files and Mail.
struct StackAccountGroupHeader: View {

    /// The section's name ("App Store Connect", "Code").
    let title: String
    let iconName: String
    let color: Color
    /// `accountGroup.header.{id}` (UI tests): the store's raw value or "code".
    let identifier: String
    let count: Int
    /// Replaces "N accounts" ("2 items" in a project); `nil`: the account count.
    var countText: String? = nil
    /// Prefix of the toggle's accessibility identifier (UI tests).
    var identifierPrefix = "accountGroup.header"
    /// Whether the section shows its accounts (only used with `onToggle`).
    var isExpanded = true
    /// Expands or collapses the section; `nil` keeps a plain header.
    var onToggle: (() -> Void)?
    /// `false`: the title alone, without "· N accounts" (one account's
    /// section, e.g. on Now).
    var showsCount = true

    var body: some View {
        HStack(spacing: 6) {
            if let onToggle {
                Button(action: onToggle) {
                    HStack(spacing: 6) {
                        buildTitle()
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: fullTitle))
                .accessibilityValue(isExpanded
                    ? Text("Expanded", comment: "VoiceOver value of a store section header of the accounts lists: the section shows its accounts.")
                    : Text(String(localized: "Collapsed")))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("\(identifierPrefix).\(identifier)")
            } else {
                buildTitle()
                Spacer(minLength: 8)
            }
        }
    }

    /// "App Store Connect · 2 accounts".
    private var fullTitle: String {
        showsCount ? "\(title) · \(countText ?? Self.countTitle(count))" : title
    }

    private func buildTitle() -> some View {
        HStack(spacing: 6) {
            Image(systemName: iconName)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            // One Text so the store name and the count stay on one line
            // ("App Store Connect · 2 accounts"), shrinking a bit before truncating.
            Text(verbatim: fullTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
        }
    }

    /// "No accounts" for 0: CLDR puts 0 in the "one" plural category in some
    /// languages (pt-BR), which would read "0 conta".
    static func countTitle(_ count: Int) -> String {
        guard count > 0 else {
            return String(localized: "No accounts",
                          comment: "Accounts summary (Settings, Home): shown instead of the account count when there are no accounts.")
        }
        return String(localized: "\(count) accounts", comment: "Accounts lists: number of accounts of a store, in its section header.")
    }
}

extension StackAccountGroupHeader {
    /// The header of one store's section.
    init(provider: ProviderType, count: Int, isExpanded: Bool = true, onToggle: (() -> Void)? = nil) {
        self.init(title: provider.displayName, iconName: provider.iconName, color: provider.color, identifier: provider.rawValue,
                  count: count, isExpanded: isExpanded, onToggle: onToggle)
    }

    /// The header of one account's section: its name after its provider's
    /// icon, no count.
    init(accountName: String, provider: ProviderType) {
        self.init(title: accountName, iconName: provider.iconName, color: provider.color, identifier: provider.rawValue,
                  count: 1, showsCount: false)
    }

    /// The header of `group` (a store, or the Code section).
    init(group: AccountProviderGroup, isExpanded: Bool = true, onToggle: (() -> Void)? = nil) {
        self.init(title: group.title, iconName: group.iconName, color: group.color, identifier: group.id,
                  count: group.accounts.count, isExpanded: isExpanded, onToggle: onToggle)
    }

    /// The header of a section of `kind` counting something else than
    /// accounts (`countText`), e.g. a project's items.
    init(kind: AccountProviderGroup.Kind, count: Int, countText: String, identifierPrefix: String,
         isExpanded: Bool = true, onToggle: (() -> Void)? = nil) {
        self.init(title: kind.title, iconName: kind.iconName, color: kind.color, identifier: kind.id,
                  count: count, countText: countText, identifierPrefix: identifierPrefix,
                  isExpanded: isExpanded, onToggle: onToggle)
    }
}

// MARK: - Groups

/// The store sections of the unified accounts lists: one `Section` per group,
/// with its header. With
/// `onSetExpanded` each section collapses from a tap on its header
/// (`Section(isExpanded:)`); the state belongs to the caller's ViewModel.
struct StackAccountGroupsSections<Row: View>: View {

    let groups: [AccountProviderGroup]
    /// Whether a group's section shows its accounts.
    var isExpanded: (AccountProviderGroup) -> Bool = { _ in true }
    /// Expands (`true`) or collapses a group; `nil`: sections can't collapse.
    var onSetExpanded: ((AccountProviderGroup, Bool) -> Void)?
    @ViewBuilder let row: (AccountModel) -> Row

    var body: some View {
        ForEach(groups) { group in
            if let onSetExpanded {
                Section(isExpanded: buildExpansion(group, onSetExpanded)) {
                    buildRows(group)
                } header: {
                    buildHeader(group) {
                        withAnimation { onSetExpanded(group, !isExpanded(group)) }
                    }
                }
            } else {
                Section {
                    buildRows(group)
                } header: {
                    buildHeader(group, onToggle: nil)
                }
            }
        }
    }

    private func buildExpansion(
        _ group: AccountProviderGroup,
        _ onSetExpanded: @escaping (AccountProviderGroup, Bool) -> Void
    ) -> Binding<Bool> {
        Binding(
            get: { isExpanded(group) },
            set: { onSetExpanded(group, $0) }
        )
    }

    private func buildRows(_ group: AccountProviderGroup) -> some View {
        ForEach(group.accounts) { account in
            row(account)
        }
    }

    private func buildHeader(_ group: AccountProviderGroup, onToggle: (() -> Void)?) -> some View {
        StackAccountGroupHeader(
            group: group,
            isExpanded: isExpanded(group),
            onToggle: onToggle
        )
    }
}

// MARK: - Summary row

/// A Home card row in the "Summary" style: `{tile} {title  count / details} ——— {chevron}`
/// (the Accounts and Projects cards). At the accessibility sizes the tile
/// goes above the text and the count below the title. Render it as the
/// `label` of a button; the tap belongs to the caller.
struct StackSummaryRow<Details: View>: View {

    let systemName: String
    let color: Color
    let title: String
    /// "3 accounts", "No projects".
    let countText: String
    /// Extra lines under the title (chips, warnings); may be empty.
    @ViewBuilder var details: () -> Details

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At the accessibility sizes the tile goes above the text, which then
        // has the row's whole width ("Contas" broke mid-word beside it).
        let layout = Self.stacksVertically(at: dynamicTypeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            // The details take the row's whole width (not a share split with
            // a Spacer), so the chips wrap against the real width.
            layout {
                StackIconTile(systemName: systemName, color: color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    buildTitle()
                    details()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    static func stacksVertically(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    /// "Accounts 3 accounts": side by side, stacked at the accessibility sizes.
    private func buildTitle() -> some View {
        let layout = Self.stacksVertically(at: dynamicTypeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
            Text(countText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

extension StackSummaryRow where Details == EmptyView {
    /// A summary row without extra lines.
    init(systemName: String, color: Color, title: String, countText: String) {
        self.init(systemName: systemName, color: color, title: title, countText: countText) { EmptyView() }
    }
}

// MARK: - Summary

/// The "Summary" style of the Accounts rows (Settings root, Home): the total,
/// how many need attention (orange) and one chip per store with its count.
struct StackAccountsSummaryView: View {

    let summary: AccountsSummary

    var body: some View {
        StackSummaryRow(
            systemName: "person.2.fill",
            color: .blue,
            title: String(localized: "Accounts"),
            countText: StackAccountGroupHeader.countTitle(summary.total)
        ) {
            if summary.needsAttention > 0 {
                Label {
                    Text("\(summary.needsAttention) need attention",
                         comment: "Accounts summary: how many accounts are disconnected or need an action.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if !summary.providers.isEmpty {
                buildChips()
            }
        }
    }

    /// The tile above the text, and the count below "Accounts", at the
    /// accessibility sizes.
    static func stacksVertically(at size: DynamicTypeSize) -> Bool {
        StackSummaryRow<EmptyView>.stacksVertically(at: size)
    }

    /// One chip per store, each at its full size (the count is never cut),
    /// wrapping onto two lines at most; the stores that don't fit become a
    /// "+N" chip.
    private func buildChips() -> some View {
        StackOverflowFlow(data: summary.providers, id: \.id, maxLines: 2) { item in
            StackCountChip(iconName: item.provider.iconName, color: item.provider.color, count: item.count)
        } overflow: { hidden in
            StackOverflowCountChip(hiddenCount: hidden)
        }
        // Every store, the hidden ones included: VoiceOver isn't limited to
        // what fits on two lines.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.chipsAccessibilityLabel(summary.providers)))
    }

    /// "Apple: 7, Firebase: 4, ...".
    static func chipsAccessibilityLabel(_ providers: [AccountsSummary.ProviderCount]) -> String {
        providers
            .map { item in
                String(localized: "\(item.provider.displayName): \(item.count)",
                       comment: "VoiceOver label of a store chip of the accounts summary. Arguments: the store, then its account count.")
            }
            .formatted(.list(type: .and, width: .narrow))
    }
}

#Preview {
    List {
        StackAccountsSummaryView(summary: AccountsSummary(
            total: 5,
            needsAttention: 1,
            providers: [.init(provider: .apple, count: 3), .init(provider: .firebase, count: 2)]
        ))
        Section {
            StackAccountRow(account: AccountModel(name: "Acme Apps", providerType: .apple, role: .admin))
            StackAccountRow(account: AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn),
                            status: AccountStatus(issues: [.signInExpired]))
        } header: {
            StackAccountGroupHeader(provider: .apple, count: 2)
        }
    }
}
