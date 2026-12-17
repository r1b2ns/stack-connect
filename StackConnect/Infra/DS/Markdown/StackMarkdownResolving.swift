import Foundation

/// Turns a document's link and image addresses into what the app can open
/// and load: absolute http(s) addresses as they are (unsafe schemes
/// dropped), relative ones against the repository the document lives in
/// (`CodeMarkdownResolver`).
protocol StackMarkdownResolving: Sendable {
    /// Where a link goes; `nil` keeps its text without a link (an anchor, an
    /// unsafe scheme, a relative path with no repository).
    func link(_ destination: String) -> URL?
    /// Where an image loads from; `nil` shows its alt text.
    func image(_ source: String) -> StackMarkdownImageSource?
}

/// Absolute http(s) only: text outside a repository (a comment, a pull
/// request description).
struct StackMarkdownWebResolver: StackMarkdownResolving {

    func link(_ destination: String) -> URL? {
        StackMarkdownAddress.absolute(destination).flatMap(CodeHostWebURL.sanitized)
    }

    func image(_ source: String) -> StackMarkdownImageSource? {
        StackMarkdownAddress.absolute(source).flatMap(CodeHostWebURL.sanitized).map { .remote(StackMarkdownAddress.rasterized($0)) }
    }
}

/// Address helpers shared by the resolvers.
enum StackMarkdownAddress {

    /// `address` when it has a scheme ("https://…"), or is scheme-relative
    /// ("//host/a.png", read as https); `nil` for a relative path or an
    /// anchor.
    static func absolute(_ address: String) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("//") { return URL(string: "https:" + trimmed) }
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else { return nil }
        return url
    }

    /// Whether `address` points inside the document ("#install").
    static func isAnchor(_ address: String) -> Bool {
        address.trimmingCharacters(in: .whitespaces).hasPrefix("#")
    }

    /// shields.io badges are SVG: their PNG twin (raster.shields.io), which
    /// UIKit can draw. Other addresses unchanged.
    static func rasterized(_ url: URL) -> URL {
        guard let host = url.host()?.lowercased(), host == "img.shields.io",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.host = "raster.shields.io"
        if components.path.lowercased().hasSuffix(".svg") {
            components.path = String(components.path.dropLast(4)) + ".png"
        }
        return components.url ?? url
    }

    /// `relative` ("../img/a.png", "./b.md", "/docs/c.png") from the folder
    /// `directory` ("" for the root) as a path from the repository's root
    /// ("img/a.png"), query and fragment dropped; `nil` when nothing's left.
    /// ".." never climbs above the root.
    static func repositoryPath(_ relative: String, from directory: String) -> String? {
        var path = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<cut]) }
        path = path.removingPercentEncoding ?? path
        guard !path.isEmpty else { return nil }
        var components: [Substring] = path.hasPrefix("/") ? [] : CodeTreeEntry.normalized(directory).split(separator: "/")
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".":  continue
            case "..": if !components.isEmpty { components.removeLast() }
            default:   components.append(part)
            }
        }
        let joined = components.joined(separator: "/")
        return joined.isEmpty ? nil : joined
    }
}
