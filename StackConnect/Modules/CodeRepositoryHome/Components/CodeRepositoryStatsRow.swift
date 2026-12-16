import SwiftUI

/// The repository home header's stats (plan `code-repositories-and-feed.md`,
/// Main board): `★ 128 stars   ⑂ 14 forks   MIT   🔗 example.com`, the
/// numbers bold in the primary colour, the rest subdued. Each part only
/// when the host says; the website opens in the browser.
struct CodeRepositoryStatsRow: View {

    let extras: CodeRepositoryExtras

    var body: some View {
        // Wraps item by item on narrow widths / large text instead of
        // truncating: "★ 31 stars  ⑂ 16 forks" stay together on the first line.
        StackFlowLayout(spacing: 16, lineSpacing: 6) { buildItems() }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildItems() -> some View {
        if let stars = extras.stars {
            buildCount(CodeRepositoryCountLabel.stars(stars), systemImage: "star")
                .accessibilityIdentifier("codeRepositoryHome.stars")
        }
        if let forks = extras.forks {
            buildCount(CodeRepositoryCountLabel.forks(forks), systemImage: "arrow.triangle.branch")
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

    /// `★ 31 stars`: the number bold in the primary colour, the word subdued.
    private func buildCount(_ label: AttributedString, systemImage: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(CodeRepositoryCountLabel.emphasized(label))
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(label.characters))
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
        CodeRepositoryCountLabel.compact(count)
    }

    /// The safe website and its domain ("example.com", "www." dropped).
    static func website(of extras: CodeRepositoryExtras) -> (url: URL, title: String)? {
        guard let url = CodeHostWebURL.sanitized(extras.website), let host = url.host(), !host.isEmpty else { return nil }
        let title = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return (url, title)
    }
}
