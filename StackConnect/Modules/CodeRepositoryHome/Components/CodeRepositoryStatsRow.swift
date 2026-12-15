import SwiftUI

/// The repository home header's stats (plan `code-repositories-and-feed.md`,
/// Main board): `★ 128   ⑂ 14   MIT   🔗 example.com`. Each part only when
/// the host says; the website opens in the browser.
struct CodeRepositoryStatsRow: View {

    let extras: CodeRepositoryExtras

    var body: some View {
        // Wraps on narrow widths / large text instead of truncating.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { buildItems() }
            VStack(alignment: .leading, spacing: 6) { buildItems() }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildItems() -> some View {
        if let stars = extras.stars {
            let count = Self.compact(stars)
            buildStat(count, systemImage: "star")
                .accessibilityLabel(CodeDiscoveryCopy.stars(count))
                .accessibilityIdentifier("codeRepositoryHome.stars")
        }
        if let forks = extras.forks {
            let count = Self.compact(forks)
            buildStat(count, systemImage: "arrow.triangle.branch")
                .accessibilityLabel(CodeDiscoveryCopy.forks(count))
                .accessibilityIdentifier("codeRepositoryHome.forks")
        }
        if let license = extras.license, !license.isEmpty {
            buildStat(license, systemImage: "building.columns")
                .lineLimit(1)
                .accessibilityLabel(CodeDiscoveryCopy.license(license))
                .accessibilityIdentifier("codeRepositoryHome.license")
        }
        if let website = Self.website(of: extras) {
            Link(destination: website.url) {
                buildStat(website.title, systemImage: "link")
                    .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .trackOpenURL(.repositoryWebsite, on: .codeRepositoryHome)
            .accessibilityLabel(CodeDiscoveryCopy.website(website.title))
            .accessibilityIdentifier("codeRepositoryHome.website")
        }
    }

    /// `★ 128`: a glyph tight against its value.
    private func buildStat(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(verbatim: text)
        }
        .accessibilityElement(children: .combine)
    }

    /// "128", "1.2K".
    static func compact(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).locale(.app))
    }

    /// The safe website and its domain ("example.com", "www." dropped).
    static func website(of extras: CodeRepositoryExtras) -> (url: URL, title: String)? {
        guard let url = CodeHostWebURL.sanitized(extras.website), let host = url.host(), !host.isEmpty else { return nil }
        let title = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return (url, title)
    }
}
