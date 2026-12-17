import SwiftUI

// MARK: - Item icon

/// An item's icon: the store icon of an app when known (as app lists draw
/// it), the store's tile otherwise (Firebase projects, repositories, apps
/// without a public icon).
struct StackProjectItemIcon: View {

    let provider: ProviderType
    let iconURL: URL?
    var size: CGFloat = 44

    var body: some View {
        switch provider {
        case .apple:
            StackAppIcon(url: iconURL, size: size, cornerRadius: size * 0.225)
        case .googlePlay:
            StackAppIcon(url: iconURL, size: size, cornerRadius: size * 0.225) {
                buildTile()
            }
        case .firebase, .github, .gitlab, .azureDevOps:
            buildTile()
        }
    }

    private func buildTile() -> some View {
        StackIconTile(systemName: provider.iconName, color: provider.color, size: size, font: size > 36 ? .title3 : .body)
    }
}

// MARK: - Item row

/// One linked item of a project: `{icon} {name / account · identifier} ——— {chevron}`.
/// Render it as the `label` of a button; the tap belongs to the caller.
struct StackProjectItemRow: View {

    let item: StackProjectResolvedItem
    var showsChevron = true
    /// A favorite of the project: a pin before the chevron.
    var isFavorite = false

    var body: some View {
        HStack(spacing: 12) {
            StackProjectItemIcon(provider: item.provider, iconURL: item.iconURL)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                StackRepositoryName(item.title, isPrivate: item.isPrivateRepository)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if item.isMissingFromCache {
                    Text("Open this account once to load its details.",
                         comment: "Projects: under a linked item that isn't in its account's saved list yet.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .italic()
                }
            }

            Spacer(minLength: 8)

            if isFavorite {
                Image(systemName: StackPinAction.pinnedSystemImage)
                    .font(.caption)
                    .foregroundStyle(StackPinAction.tint)
                    .accessibilityLabel(StackPinAction.pinnedTitle)
            }

            if showsChevron && item.route != nil {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "Acme Inc. · com.acme.app": the account, then the item's identifier
    /// when it isn't already the title.
    private var subtitle: String {
        var parts = [item.account.name]
        if let detail = item.detail, !detail.isEmpty, detail != item.title {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Group header

extension StackAccountGroupHeader {
    /// The header of a project's store section: "Code · 2 items".
    init(projectGroup group: StackProjectItemGroup, isExpanded: Bool = true, onToggle: (() -> Void)? = nil) {
        self.init(
            kind: group.kind,
            count: group.items.count,
            countText: StackProjectCopy.itemCount(group.items.count),
            identifierPrefix: "projectGroup.header",
            isExpanded: isExpanded,
            onToggle: onToggle
        )
    }

    /// The header of a project's Pinned section: a pin, "Pinned" and
    /// the item count, like the store sections
    /// (`projectGroup.header.favorites`).
    init(projectFavoritesCount count: Int, isExpanded: Bool = true, onToggle: (() -> Void)? = nil) {
        self.init(
            title: StackPinAction.pinnedSectionTitle,
            iconName: StackPinAction.pinnedSystemImage,
            color: StackPinAction.tint,
            identifier: StackProjectUiState.favoritesSectionId,
            count: count,
            countText: StackProjectCopy.itemCount(count),
            identifierPrefix: "projectGroup.header",
            isExpanded: isExpanded,
            onToggle: onToggle
        )
    }
}

// MARK: - Color

extension StackProjectColor {

    var color: Color {
        switch self {
        case .blue:   return .blue
        case .green:  return .green
        case .orange: return .orange
        case .purple: return .purple
        case .pink:   return .pink
        case .gray:   return .gray
        }
    }

    /// VoiceOver name of the swatch.
    var name: String {
        switch self {
        case .blue:   return String(localized: "Blue", comment: "Project color: name of the blue swatch.")
        case .green:  return String(localized: "Green", comment: "Project color: name of the green swatch.")
        case .orange: return String(localized: "Orange", comment: "Project color: name of the orange swatch.")
        case .purple: return String(localized: "Purple", comment: "Project color: name of the purple swatch.")
        case .pink:   return String(localized: "Pink", comment: "Project color: name of the pink swatch.")
        case .gray:   return String(localized: "Gray", comment: "Project color: name of the gray swatch.")
        }
    }
}
