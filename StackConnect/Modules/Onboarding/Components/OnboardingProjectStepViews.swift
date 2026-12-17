import SwiftUI

private let projectEyebrowColor: Color = .orange

// MARK: - Suggestions

/// "Start from what you have": the products found across the accounts.
struct OnboardingProjectSuggestionsView: View {

    let suggestions: [ProjectSuggestion]
    /// "Suggestions:" above the first card.
    let showsTitle: Bool
    let onPick: (ProjectSuggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StackStepHeader(eyebrow: OnboardingFlowCopy.projectEyebrow(step: 1), eyebrowColor: projectEyebrowColor,
                            title: OnboardingFlowCopy.suggestionsTitle, message: OnboardingFlowCopy.suggestionsMessage)
            if suggestions.isEmpty {
                StackCardSection {
                    Text(OnboardingFlowCopy.noSuggestions)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if showsTitle {
                        // Inset like the cards' content, as StackCardSection's header.
                        StackSectionTitle(title: OnboardingFlowCopy.suggestionsSectionTitle)
                            .padding(.horizontal, 14)
                            .accessibilityIdentifier("onboarding.project.suggestions.title")
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(suggestions) { suggestion in
                            buildCard(suggestion)
                        }
                    }
                }
            }
        }
    }

    private func buildCard(_ suggestion: ProjectSuggestion) -> some View {
        Button {
            onPick(suggestion)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(suggestion.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(StackProjectCopy.itemCount(suggestion.members.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                StackFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(suggestion.members, id: \.candidate.item) { member in
                        StackTagChip(title: member.candidate.title,
                                     systemImage: member.candidate.provider?.iconName,
                                     tint: member.candidate.provider?.color ?? .gray)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.project.suggestion")
    }
}

// MARK: - Name and color

struct OnboardingProjectNameView: View {

    @Binding var name: String
    @Binding var color: StackProjectColor
    let onSubmit: () -> Void

    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StackStepHeader(eyebrow: OnboardingFlowCopy.projectEyebrow(step: 2), eyebrowColor: projectEyebrowColor,
                            title: OnboardingFlowCopy.nameTitle)
            StackCardSection(title: OnboardingFlowCopy.nameField) {
                StackProjectCopy.nameCounter(for: name)
            } content: {
                TextField(OnboardingFlowCopy.namePlaceholder, text: $name)
                    .font(.body)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .focused($isNameFocused)
                    .onSubmit(onSubmit)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("onboarding.project.name")
            }
            StackCardSection(title: OnboardingFlowCopy.colorField, footer: OnboardingFlowCopy.noEnvironments) {
                StackColorSwatchPicker(items: StackProjectColor.allCases, selection: $color,
                                       color: \.color, name: \.name)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .onAppear {
            if name.isEmpty { isNameFocused = true }
        }
    }
}

// MARK: - Items

/// Link Items: the suggestion's items (checked in place), then one row per
/// store (or Code) with items, opening them by company. A long flat list of
/// every app of every account was hard to scan.
struct OnboardingProjectItemsView: View {

    let suggested: [OnboardingProjectItemRow]
    /// "Added by you": checked items not in Suggested, by store.
    let manual: [OnboardingProjectItemSection]
    let providers: [OnboardingProjectProviderSummary]
    let selection: Set<StackProjectItem>
    let reason: (StackProjectItem) -> ProjectSuggestionReason?
    let onToggle: (StackProjectItem) -> Void
    let onOpenProvider: (AccountProviderGroup.Kind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StackStepHeader(eyebrow: OnboardingFlowCopy.projectEyebrow(step: 3), eyebrowColor: projectEyebrowColor,
                            title: OnboardingFlowCopy.itemsTitle, message: OnboardingFlowCopy.itemsMessage)
            if providers.isEmpty {
                StackCardSection {
                    Text(OnboardingFlowCopy.noItems)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(14)
                }
            }
            if !suggested.isEmpty {
                StackCardSection(title: OnboardingFlowCopy.suggestedItems) {
                    ForEach(Array(suggested.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { StackCardDivider() }
                        OnboardingProjectItemCheckRow(row: row, subtitle: row.subtitle, isChecked: selection.contains(row.item),
                                                      reason: reason(row.item), onToggle: onToggle)
                    }
                }
            }
            if !manual.isEmpty {
                buildManualSection()
            }
            if !providers.isEmpty {
                StackCardSection(title: suggested.isEmpty && manual.isEmpty ? nil : OnboardingFlowCopy.allItems) {
                    ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                        if index > 0 { StackCardDivider() }
                        buildProviderRow(provider)
                    }
                }
            }
        }
    }

    /// One flat list, or one sub-header per store when several are mixed.
    private func buildManualSection() -> some View {
        let showsStores = manual.count > 1
        return StackCardSection(title: OnboardingFlowCopy.addedByYou) {
            ForEach(Array(manual.enumerated()), id: \.element.id) { sectionIndex, section in
                if showsStores {
                    if sectionIndex > 0 { StackCardDivider() }
                    Label(section.title, systemImage: section.kind.iconName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 || (!showsStores && sectionIndex > 0) { StackCardDivider() }
                    OnboardingProjectItemCheckRow(row: row, subtitle: row.subtitle, isChecked: selection.contains(row.item),
                                                  reason: nil, onToggle: onToggle)
                }
            }
        }
    }

    private func buildProviderRow(_ provider: OnboardingProjectProviderSummary) -> some View {
        Button {
            onOpenProvider(provider.kind)
        } label: {
            StackListRow(icon: provider.kind.iconName, iconColor: provider.kind.color, title: provider.kind.title,
                         subtitle: OnboardingFlowCopy.providerSummary(selected: provider.selectedCount, of: provider.itemCount))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("onboarding.project.provider.\(provider.id)")
    }
}

/// One store's (or Code's) items, by company, pushed from Link Items. Each
/// company header checks or unchecks all its rows shown; a long list gets a
/// search by name and identifier.
struct OnboardingProjectProviderItemsView: View {

    let kind: AccountProviderGroup.Kind
    let companies: [OnboardingProjectItemCompany]
    let showsSearch: Bool
    @Binding var query: String
    let selection: Set<StackProjectItem>
    let reason: (StackProjectItem) -> ProjectSuggestionReason?
    let onToggle: (StackProjectItem) -> Void
    let onToggleCompany: (OnboardingProjectItemCompany) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            StackStepHeader(eyebrow: OnboardingFlowCopy.projectEyebrow(step: 3), eyebrowColor: projectEyebrowColor,
                            title: kind.title, message: OnboardingFlowCopy.providerItemsMessage)
            if showsSearch {
                StackInlineSearchField(text: $query, prompt: OnboardingFlowCopy.searchItems,
                                       accessibilityIdentifier: "onboarding.project.items.search")
                    .trackSearch(query: query, resultCount: companies.reduce(0) { $0 + $1.rows.count },
                                 on: .onboardingProjectItemsProvider)
            }
            if companies.isEmpty {
                Text(StackSearch.isActive(query) ? OnboardingFlowCopy.noMatchingItems(StackSearch.normalized(query)) : OnboardingFlowCopy.noItems)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            }
            ForEach(companies) { company in
                StackCardSection(title: company.name) {
                    buildSelectAll(company)
                } content: {
                    ForEach(Array(company.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { StackCardDivider() }
                        OnboardingProjectItemCheckRow(row: row, subtitle: row.detail, isChecked: selection.contains(row.item),
                                                      reason: reason(row.item), onToggle: onToggle)
                    }
                }
            }
        }
    }

    private func buildSelectAll(_ company: OnboardingProjectItemCompany) -> some View {
        let isFullySelected = company.isFullySelected(selection)
        return Button(isFullySelected ? OnboardingFlowCopy.deselectAll : OnboardingFlowCopy.selectAll) {
            onToggleCompany(company)
        }
        .accessibilityLabel(isFullySelected ? OnboardingFlowCopy.deselectAllLabel(company.name)
                                             : OnboardingFlowCopy.selectAllLabel(company.name))
        .accessibilityIdentifier("onboarding.project.company.selectAll")
    }
}

/// An item of Link Items (Suggested, Added by you) or under its company:
/// `{◉ / ○} {icon} {name / subtitle / [reason]}`. The reason chip sits under
/// the subtitle so the name and identifier use the full width and wrap to
/// two lines: variants ("Acme", "Acme HML") stay distinguishable.
private struct OnboardingProjectItemCheckRow: View {

    let row: OnboardingProjectItemRow
    let subtitle: String?
    let isChecked: Bool
    let reason: ProjectSuggestionReason?
    let onToggle: (StackProjectItem) -> Void

    var body: some View {
        Button {
            onToggle(row.item)
        } label: {
            StackCheckRow(title: row.title, subtitle: subtitle, isChecked: isChecked, lineLimit: 2, isPrivate: row.isPrivate) {
                StackProjectItemIcon(provider: row.provider, iconURL: row.iconURL, size: 32)
            } below: {
                if let reason {
                    StackCapsuleBadge(title: reason.title, color: reason.isWeak ? .orange : .blue)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Review

/// The project before it is created: its name (editable in place, same
/// rule as the Name step), an optional description, then one read-only row
/// per item, by store.
struct OnboardingProjectReviewView: View {

    @Binding var name: String
    @Binding var description: String
    let draft: OnboardingProjectDraft
    let sections: [OnboardingProjectItemSection]
    let errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StackStepHeader(eyebrow: OnboardingFlowCopy.projectEyebrow(step: 4), eyebrowColor: projectEyebrowColor,
                            title: OnboardingFlowCopy.reviewTitle)
            buildHeader()
            buildDescription()
            ForEach(sections) { section in
                buildSection(section)
            }
            Text(OnboardingFlowCopy.reviewFootnote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    /// The color tile, the name (edited in place) and the item count.
    private func buildHeader() -> some View {
        StackCardSection(footer: draft.trimmedName.isEmpty ? OnboardingFlowCopy.nameRequired : nil) {
            HStack(spacing: 12) {
                StackIconTile(systemName: StackProjectCopy.systemImage, color: draft.color.color, size: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    TextField(OnboardingFlowCopy.namePlaceholder, text: $name)
                        .font(.headline)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .accessibilityLabel(OnboardingFlowCopy.nameField)
                        .accessibilityIdentifier("onboarding.project.review.name")
                    HStack(alignment: .firstTextBaseline) {
                        Text(StackProjectCopy.itemCount(draft.items.count))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        StackProjectCopy.nameCounter(for: name)
                    }
                }
                Image(systemName: "pencil")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
        }
    }

    private func buildDescription() -> some View {
        StackCardSection(title: StackProjectCopy.descriptionTitle) {
            TextField(StackProjectCopy.descriptionPlaceholder, text: $description, axis: .vertical)
                .font(.body)
                .lineLimit(3...5)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .accessibilityIdentifier("onboarding.project.review.description")
        }
    }

    /// One read-only row per item: icon, name, "Account · identifier".
    private func buildSection(_ section: OnboardingProjectItemSection) -> some View {
        StackCardSection(title: section.title) {
            ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { StackCardDivider() }
                buildItemRow(row)
            }
        }
    }

    private func buildItemRow(_ row: OnboardingProjectItemRow) -> some View {
        StackCheckRow(title: row.title, subtitle: row.subtitle, isChecked: true, lineLimit: 2, isPrivate: row.isPrivate) {
            StackProjectItemIcon(provider: row.provider, iconURL: row.iconURL, size: 32)
        }
        .readOnly()
    }
}

// MARK: - Created

struct OnboardingProjectCreatedView: View {

    let projects: [OnboardingCreatedProject]

    var body: some View {
        let last = projects.last
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark")
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background((last?.color.color ?? .accentColor), in: Circle())
                .accessibilityHidden(true)
            StackStepHeader(title: OnboardingFlowCopy.projectReady(last?.name ?? ""),
                            message: OnboardingFlowCopy.projectReadyMessage)
            StackCardSection {
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 { StackCardDivider() }
                    HStack(spacing: 12) {
                        Circle()
                            .fill(project.color.color)
                            .frame(width: 12, height: 12)
                            .accessibilityHidden(true)
                        Text(project.name)
                            .font(.body)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(StackProjectCopy.itemCount(project.itemCount))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 16)
    }
}
