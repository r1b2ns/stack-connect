import Foundation

// MARK: - Transport

/// Sends one HTTP request. Production uses `URLSessionCodeHostTransport.session`
/// (built from `URLSessionConfiguration.default`, so the network audit records
/// the calls, its `Authorization` / `PRIVATE-TOKEN` headers masked); tests
/// answer from fixtures.
protocol CodeHostHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionCodeHostTransport: CodeHostHTTPTransport {
    /// The code hosts' own session: its delegate refuses every redirect to
    /// another origin (`CodeHostRedirectGuard`), so the token headers never
    /// follow one. Lazy, so it's built after the network audit installed
    /// itself on the default configuration.
    static let session: URLSession = URLSession(
        configuration: .default,
        delegate: CodeHostRedirectGuard(),
        delegateQueue: nil
    )

    var session: URLSession = URLSessionCodeHostTransport.session

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CodeHostError.invalidResponse }
        return (data, http)
    }
}

/// Refuses an HTTP redirect to another origin (scheme, host, port) than the
/// request's own: `URLSession` copies custom headers such as `PRIVATE-TOKEN`
/// onto the redirected request, so a host (or anything in between) answering
/// 3xx to another server would hand it the token. The refused redirect
/// completes with its 3xx answer (`CodeHostError.server`). Same-origin
/// redirects go through.
final class CodeHostRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(Self.allowedRedirect(request, from: task.originalRequest?.url ?? response.url))
    }

    /// The `URLProtocol` property marking a code host request, so an
    /// intercepting protocol that runs it on a session of its own (the
    /// network audit's forwarder) applies the same rule
    /// (`allowedRedirect(_:for:)`).
    static let pinnedOriginKey = "StackConnect.CodeHosts.pinnedOrigin"

    /// `request` marked with `pinnedOriginKey`.
    static func marked(_ request: URLRequest) -> URLRequest {
        guard let mutable = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { return request }
        URLProtocol.setProperty(true, forKey: pinnedOriginKey, in: mutable)
        return mutable as URLRequest
    }

    /// For a session that isn't the code hosts' own: `redirect` unchanged
    /// unless `original` is a marked code host request, then
    /// `allowedRedirect(_:from:)`.
    static func allowedRedirect(_ redirect: URLRequest, for original: URLRequest?) -> URLRequest? {
        guard let original, URLProtocol.property(forKey: pinnedOriginKey, in: original) != nil else { return redirect }
        return allowedRedirect(redirect, from: original.url)
    }

    /// `request` when it stays on `origin`'s origin, else `nil` (logged with
    /// a category, never the URLs: they name repositories).
    static func allowedRedirect(_ request: URLRequest, from origin: URL?) -> URLRequest? {
        guard let origin, let target = request.url, CodeHostOrigin(origin) != nil,
              CodeHostOrigin(origin) == CodeHostOrigin(target) else {
            Log.print.error("[CodeHosts] Refused a redirect: cross_origin")
            return nil
        }
        return request
    }
}

/// Scheme, host and port of a URL (the port made explicit for http / https),
/// compared case-insensitively: what a token may be sent to.
struct CodeHostOrigin: Equatable, Sendable {
    let scheme: String
    let host: String
    let port: Int?

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        self.scheme = scheme
        self.host = host
        switch (url.port, scheme) {
        case (let port?, _): self.port = port
        case (nil, "https"): self.port = 443
        case (nil, "http"):  self.port = 80
        default:             self.port = nil
        }
    }
}

// MARK: - Client

/// The GET-only HTTP layer the three adapters share: authentication headers,
/// status mapping (`CodeHostError`), rate limits and pagination helpers.
struct CodeHostHTTPClient: Sendable {

    let host: CodeHostKind
    let transport: CodeHostHTTPTransport
    /// Headers added to every request (authentication, API version).
    let headers: [String: String]
    /// Pages read at most per listing, so a huge account can't loop forever.
    var maxPages = 20
    /// Now, for `X-RateLimit-Reset` (tests pin it).
    var now: @Sendable () -> Date = { Date() }

    /// `GET url`: the body of a 2xx answer and its headers.
    func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        // So an intercepting protocol's own session refuses cross-origin
        // redirects too (the token headers go with this request).
        request = CodeHostRedirectGuard.marked(request)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw CodeHostError.from(error)
        }
        if let error = Self.error(for: response, now: now()) {
            // Never the URL: it names repositories (and the organization).
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) request failed: \(error.category, privacy: .public) (\(response.statusCode))")
            throw error
        }
        return (data, response)
    }

    /// `GET url` decoded as `T`.
    func get<T: Decodable>(_ type: T.Type, from url: URL) async throws -> (T, HTTPURLResponse) {
        let (data, response) = try await get(url)
        return (try Self.decode(type, from: data), response)
    }

    /// Every page of a listing that paginates with the `Link` header (GitHub,
    /// GitLab), up to `maxPages`.
    func getAllPages<Item: Decodable>(_ type: [Item].Type, from url: URL) async throws -> [Item] {
        var items: [Item] = []
        var next: URL? = url
        var pages = 0
        while let pageURL = next, pages < maxPages {
            let (page, response) = try await get(type, from: pageURL)
            items.append(contentsOf: page)
            pages += 1
            next = pinned(Self.nextPageURL(response), to: url)
        }
        return items
    }

    /// `next` when it is on the origin of `first` (the account's base URL a
    /// listing starts from), else `nil`: the token headers go with every page,
    /// so a `Link` header pointing at another host ends the listing instead.
    func pinned(_ next: URL?, to first: URL) -> URL? {
        guard let next else { return nil }
        guard let origin = CodeHostOrigin(first), CodeHostOrigin(next) == origin else {
            // Never the URL: it names repositories.
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) pagination stopped: cross_origin_next_page")
            return nil
        }
        return next
    }

    // MARK: - Status mapping

    /// `nil` for a 2xx answer, else the error it means. A 403 with no
    /// requests left (`X-RateLimit-Remaining: 0`, GitHub's primary limit) or
    /// with `Retry-After` (secondary limits) is a rate limit, not a scope.
    static func error(for response: HTTPURLResponse, now: Date) -> CodeHostError? {
        let status = response.statusCode
        switch status {
        case 200..<300:
            return nil
        case 401:
            return .invalidToken
        case 403:
            if response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
                || response.value(forHTTPHeaderField: "Retry-After") != nil {
                return .rateLimited(retryAfter: retryAfter(response, now: now))
            }
            return .missingScope
        case 404:
            return .notFound
        case 429:
            return .rateLimited(retryAfter: retryAfter(response, now: now))
        default:
            return .server(statusCode: status)
        }
    }

    /// Seconds to wait: `Retry-After` (seconds), else a reset time
    /// (`X-RateLimit-Reset` on GitHub, `RateLimit-Reset` on GitLab, epoch
    /// seconds).
    static func retryAfter(_ response: HTTPURLResponse, now: Date) -> TimeInterval? {
        if let value = response.value(forHTTPHeaderField: "Retry-After"),
           let seconds = TimeInterval(value.trimmingCharacters(in: .whitespaces)) {
            return max(0, seconds)
        }
        for name in ["X-RateLimit-Reset", "RateLimit-Reset"] {
            if let value = response.value(forHTTPHeaderField: name),
               let epoch = TimeInterval(value.trimmingCharacters(in: .whitespaces)) {
                return max(0, epoch - now.timeIntervalSince1970)
            }
        }
        return nil
    }

    // MARK: - Pagination

    /// The `rel="next"` URL of a `Link` header (RFC 8288), as GitHub and
    /// GitLab send it.
    static func nextPageURL(_ response: HTTPURLResponse) -> URL? {
        guard let link = response.value(forHTTPHeaderField: "Link") else { return nil }
        return nextPageURL(linkHeader: link)
    }

    static func nextPageURL(linkHeader: String) -> URL? {
        for part in linkHeader.split(separator: ",") {
            let sections = part.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let target = sections.first, target.hasPrefix("<"), target.hasSuffix(">") else { continue }
            let isNext = sections.dropFirst().contains { parameter in
                let compact = parameter.replacingOccurrences(of: " ", with: "").lowercased()
                return compact == "rel=\"next\"" || compact == "rel=next"
            }
            if isNext {
                return URL(string: String(target.dropFirst().dropLast()))
            }
        }
        return nil
    }

    // MARK: - Decoding

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw CodeHostError.invalidResponse
        }
    }

    // MARK: - URLs

    /// `base` + `path` (already percent-encoded where needed) + `query`.
    static func url(_ base: URL, path: String, query: [(String, String)] = []) -> URL? {
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        guard var components = URLComponents(string: text + path) else { return nil }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            // `+` is a space for some servers: encode it.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }

    /// One path segment, percent-encoded (`/` included), e.g. an Azure DevOps
    /// project name with spaces or a GitHub tag with a slash.
    static func segment(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

// MARK: - Dates

/// ISO 8601 dates as the hosts send them: with or without fractional
/// seconds (Azure DevOps sends seven digits), `Z` or an offset.
enum CodeHostDate {

    static func parse(_ raw: String?) -> Date? {
        guard var text = raw?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        // Keep at most three fractional digits: the formatter reads no more.
        if let dot = text.firstIndex(of: ".") {
            let afterDot = text.index(after: dot)
            var end = afterDot
            while end < text.endIndex, text[end].isNumber { end = text.index(after: end) }
            let digits = text[afterDot..<end]
            let kept = digits.prefix(3)
            text.replaceSubrange(afterDot..<end, with: kept.isEmpty ? "0" : String(kept))
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
