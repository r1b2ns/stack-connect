import SwiftUI

// MARK: - Copy

/// Strings shared by the Projects screens.
enum ProjectCopy {
    /// "3 items linked": how many items (apps, Firebase projects…) a project
    /// links, whatever their service.
    static func itemsLinked(_ count: Int) -> String {
        String(localized: "\(count) items linked", comment: "Projects: how many items a project links (apps, Firebase projects, repositories), whatever their service.")
    }
}

// MARK: - Project icon

/// A project's icon: its initials on its color (`ProjectIcon.initials`).
/// `.linkedApp` shows the initials too until phase 2 lets the user pick an
/// app's icon.
struct ProjectIconView: View {

    let name: String
    let color: ProjectColor
    var size: CGFloat = 44

    var body: some View {
        StackMonogramTile(text: ProjectModel.initials(of: name), color: color.color, size: size)
    }
}

// MARK: - Service badges

/// One small tile per linked service, e.g. the App Store, Google Play and
/// Firebase badges of a project card.
struct ProjectServiceBadges: View {

    let services: [ProjectLinkService]
    var size: CGFloat = 20

    var body: some View {
        HStack(spacing: 4) {
            ForEach(services, id: \.self) { service in
                StackIconTile(systemName: service.systemImage, color: service.color, size: size, font: .system(size: size * 0.5))
                    .accessibilityLabel(service.displayName)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Item icon

/// The icon of a linked item: the app's store icon when known, else its
/// service tile.
struct ProjectItemIcon: View {

    let service: ProjectLinkService?
    let iconURL: URL?
    var size: CGFloat = 32

    var body: some View {
        StackAppIcon(url: iconURL, size: size) {
            buildServiceTile()
        }
    }

    private func buildServiceTile() -> some View {
        StackIconTile(
            systemName: service?.systemImage ?? "questionmark",
            color: service?.color ?? .gray,
            size: size
        )
    }
}

// MARK: - Link row

/// A linked item in a project: icon, name, "service · account", and its
/// status or why it is unavailable.
struct ProjectLinkRow: View {

    let info: ProjectLinkInfo

    var body: some View {
        HStack(spacing: 12) {
            ProjectItemIcon(service: info.service, iconURL: info.iconURL)
                .opacity(info.isAvailable ? 1 : 0.4)

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.body)
                    .foregroundStyle(info.isAvailable ? .primary : .secondary)
                    .lineLimit(1)
                Text(info.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let detail = info.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                buildStatus()
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buildStatus() -> some View {
        if let unavailability = info.unavailability {
            Label(unavailability.message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if let status = info.status {
            Text(status.text)
                .font(.caption)
                .foregroundStyle(status.color.swiftUIColor)
        }
    }
}
