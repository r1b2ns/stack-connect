import SwiftUI

/// One release (Releases): `{📦} {title [Latest] / v2.6.0 · 4 days ago} ›`.
/// Render it as the label of a button; the tap belongs to the caller.
struct CodeReleaseRow: View {

    let release: CodeRelease

    var body: some View {
        let badge = CodeReleaseBadge(release: release)
        StackListRow(icon: "shippingbox", iconColor: .orange, title: release.title,
                     subtitle: Self.subtitle(of: release),
                     titleBadge: badge?.title, titleBadgeColor: badge?.color ?? .blue)
            .contentShape(Rectangle())
    }

    /// "v2.6.0 · 4 days ago": the tag when the title isn't it, and when.
    static func subtitle(of release: CodeRelease) -> String? {
        let tag = release.title == release.tagName ? nil : release.tagName
        let when = release.publishedAt?.formatted(.relative(presentation: .named).locale(.app))
        let parts = [tag, when].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The state capsule of a release: Draft, Pre-release or Latest (none for
/// an older release).
struct CodeReleaseBadge: Equatable {
    let title: String
    let color: Color

    init?(release: CodeRelease) {
        if release.isDraft {
            self.init(title: CodeDiscoveryCopy.draftBadge, color: .gray)
        } else if release.isPrerelease {
            self.init(title: CodeDiscoveryCopy.prereleaseBadge, color: .orange)
        } else if release.isLatest {
            self.init(title: CodeDiscoveryCopy.latestBadge, color: .green)
        } else {
            return nil
        }
    }

    private init(title: String, color: Color) {
        self.title = title
        self.color = color
    }
}
