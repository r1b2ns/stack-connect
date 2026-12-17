import Foundation

/// The HTML READMEs mix into Markdown (`<p align="center"><img …></p>`,
/// `<picture>`, `<a href><img></a>`, `<br>`, `<details>`), read as tokens:
/// the parser keeps images, line breaks, links and a few inline styles and
/// drops every other tag, so no raw HTML ever shows.
enum StackMarkdownHTML {

    enum Token: Equatable {
        case text(String)
        /// `name` lowercased, without `/`; `attributes` by lowercased name.
        case open(name: String, attributes: [String: String])
        case close(name: String)
    }

    /// `html` as text and tags, comments dropped, entities decoded in text
    /// and attribute values.
    static func tokens(_ html: String) -> [Token] {
        let source = html.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        guard let regex = try? NSRegularExpression(pattern: "<(/?)([a-zA-Z][a-zA-Z0-9-]*)([^>]*)>") else { return [.text(decodeEntities(source))] }
        var tokens: [Token] = []
        var cursor = source.startIndex
        for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let whole = Range(match.range, in: source), let nameRange = Range(match.range(at: 2), in: source) else { continue }
            if cursor < whole.lowerBound {
                tokens.append(.text(decodeEntities(String(source[cursor..<whole.lowerBound]))))
            }
            let name = source[nameRange].lowercased()
            let isClosing = Range(match.range(at: 1), in: source).map { !source[$0].isEmpty } ?? false
            if isClosing {
                tokens.append(.close(name: name))
            } else {
                let rawAttributes = Range(match.range(at: 3), in: source).map { String(source[$0]) } ?? ""
                tokens.append(.open(name: name, attributes: attributes(rawAttributes)))
                // `<br/>`, `<img … />`: nothing to close.
            }
            cursor = whole.upperBound
        }
        if cursor < source.endIndex {
            tokens.append(.text(decodeEntities(String(source[cursor...]))))
        }
        return tokens
    }

    /// `name="value"`, `name='value'`, `name=value`, bare `name`.
    static func attributes(_ raw: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: "([a-zA-Z_:][a-zA-Z0-9_:.-]*)(?:\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>/]+)))?") else { return [:] }
        var result: [String: String] = [:]
        for match in regex.matches(in: raw, range: NSRange(raw.startIndex..., in: raw)) {
            guard let nameRange = Range(match.range(at: 1), in: raw) else { continue }
            let value = (2...4).lazy.compactMap { Range(match.range(at: $0), in: raw) }.first.map { String(raw[$0]) } ?? ""
            result[raw[nameRange].lowercased()] = decodeEntities(value)
        }
        return result
    }

    /// The first address of a `srcset` ("a.png 1x, b.png 2x" → "a.png").
    static func firstSource(ofSet srcset: String) -> String? {
        srcset.split(separator: ",").first?
            .trimmingCharacters(in: .whitespaces)
            .split(separator: " ").first.map(String.init)
    }

    /// A size attribute in points ("120", "120px"); percentages and junk
    /// are `nil`.
    static func length(_ value: String?) -> CGFloat? {
        guard var value = value?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return nil }
        if value.hasSuffix("px") { value.removeLast(2) }
        guard let number = Double(value), number > 0 else { return nil }
        return CGFloat(number)
    }

    /// `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`, `&apos;`, `&nbsp;` and
    /// numeric references.
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "copy": "©", "reg": "®",
                     "mdash": "—", "ndash": "–", "hellip": "…", "middot": "·"]
        guard let regex = try? NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);") else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: text), let bodyRange = Range(match.range(at: 1), in: text) else { continue }
            let body = String(text[bodyRange])
            var replacement: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                replacement = UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if body.hasPrefix("#") {
                replacement = UInt32(body.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                replacement = named[body.lowercased()]
            }
            if let replacement {
                result.replaceSubrange(Range(match.range, in: result) ?? whole, with: replacement)
            }
        }
        return result
    }

    /// Tags that end a paragraph in an HTML block.
    static let blockTags: Set<String> = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "details", "summary", "table", "tr",
                                         "ul", "ol", "li", "blockquote", "center", "section", "hr", "pre", "picture"]
}
