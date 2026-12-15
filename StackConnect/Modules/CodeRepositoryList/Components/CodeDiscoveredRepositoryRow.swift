import SwiftUI

/// A result of the search on the whole host: `{initial tile} {name /
/// owner · ★ stars · language} ——— {eye} {chevron}` (plan
/// `code-repositories-and-feed.md`, Repositories board).
struct CodeDiscoveredRepositoryRow: View {

    let result: CodeDiscoveredRepository
    let isWatched: Bool

    var body: some View {
        HStack(spacing: 12) {
            CodeRepositoryInitialTile(name: result.repository.name)

            VStack(alignment: .leading, spacing: 2) {
                Text(result.repository.name)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel(accessibilitySubtitle)
            }

            Spacer(minLength: 8)

            if isWatched {
                CodeRepositoryWatchingIcon()
            }

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var stars: String? {
        result.extras.stars.map(CodeRepositoryStatsRow.compact)
    }

    /// "orbitkit · ★ 1.2K · Swift".
    private var subtitle: String {
        [result.owner, stars.map { "★ \($0)" }, result.extras.language]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var accessibilitySubtitle: String {
        [result.owner, stars.map(CodeRepositoryListCopy.stars), result.extras.language]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// The eye of a repository the token's user watches on the host.
struct CodeRepositoryWatchingIcon: View {
    var body: some View {
        Image(systemName: "eye")
            .font(.caption)
            .foregroundStyle(.tint)
            .accessibilityLabel(CodeRepositoryListCopy.watching)
    }
}

/// A rounded tile with a repository's first letter, its color picked from
/// the name (stable between launches).
struct CodeRepositoryInitialTile: View {

    let name: String
    var size: CGFloat = 36

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private static let palette: [Color] = [.orange, .blue, .indigo, .purple, .teal, .pink, .green, .brown]

    var body: some View {
        RoundedRectangle(cornerRadius: size * scale / 4, style: .continuous)
            .fill(Self.color(for: name))
            .frame(width: size * scale, height: size * scale)
            .overlay {
                Text(verbatim: Self.initial(of: name))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }

    static func initial(of name: String) -> String {
        name.first.map { String($0).uppercased() } ?? "?"
    }

    /// A stable pick (`hashValue` changes between launches).
    static func color(for name: String) -> Color {
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }
}
