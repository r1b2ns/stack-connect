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
        let expected = task.originalRequest.map { URLProtocol.property(forKey: Self.expectsRedirectKey, in: $0) != nil } ?? false
        completionHandler(Self.allowedRedirect(request, from: task.originalRequest?.url ?? response.url, expected: expected))
    }

    /// The `URLProtocol` property marking a request whose answer may be a
    /// redirect to another origin on purpose (GitHub job logs: a pre-signed
    /// download URL). The redirect is refused all the same (the token
    /// headers never follow it); the caller reads its `Location` and fetches
    /// it without them (`CodeHostHTTPClient.getLog`). Only the log level
    /// changes.
    static let expectsRedirectKey = "StackConnect.CodeHosts.expectsRedirect"

    /// `request` marked with `expectsRedirectKey`.
    static func markedExpectingRedirect(_ request: URLRequest) -> URLRequest {
        guard let mutable = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { return request }
        URLProtocol.setProperty(true, forKey: expectsRedirectKey, in: mutable)
        return mutable as URLRequest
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
    static func allowedRedirect(_ request: URLRequest, from origin: URL?, expected: Bool = false) -> URLRequest? {
        guard let origin, let target = request.url, CodeHostOrigin(origin) != nil,
              CodeHostOrigin(origin) == CodeHostOrigin(target) else {
            if expected {
                Log.print.info("[CodeHosts] Not following a redirect: cross_origin_download")
            } else {
                Log.print.error("[CodeHosts] Refused a redirect: cross_origin")
            }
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

/// The HTTP layer the three adapters share: authentication headers, status
/// mapping (`CodeHostError`), rate limits and pagination helpers. Reads are
/// GETs; the only writes are the CI actions (`CodeHostCIWriting`: POST /
/// PATCH with a JSON body, `write(_:_:body:)`) and the pull request reviews
/// and merges (`CodePullRequestWriting`: POST / PUT / PATCH / DELETE,
/// `pullRequestWrite(_:_:body:rules:)`).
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
        let (data, response) = try await send(authenticatedRequest(url))
        try check(response)
        return (data, response)
    }

    // MARK: - Writes (CI actions, pull request reviews and merges)

    enum WriteMethod: String, Sendable {
        case post = "POST"
        case patch = "PATCH"
        case put = "PUT"
        case delete = "DELETE"
    }

    /// `method url` with `body` encoded as JSON (none when `nil`): the body of
    /// a 2xx answer (often empty: 202 / 204) and its headers. Mapped like a
    /// read, plus: 409 / 422 (and 400, which Azure DevOps answers for a stage
    /// it can't retry) are `.actionRejected`. Never logs the URL or the body.
    /// `contentType` is the body's type (Azure DevOps work items take a JSON
    /// Patch: `application/json-patch+json`).
    func write(_ method: WriteMethod, _ url: URL, body: (some Encodable)?,
               contentType: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        var request = authenticatedRequest(url)
        request.httpMethod = method.rawValue
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw CodeHostError.invalidResponse
            }
        }
        let (data, response) = try await send(request)
        if let error = Self.writeError(for: response, now: now()) {
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) \(method.rawValue, privacy: .public) failed: \(error.category, privacy: .public) (\(response.statusCode))")
            throw error
        }
        return (data, response)
    }

    /// `write` without a body.
    func write(_ method: WriteMethod, _ url: URL) async throws -> (Data, HTTPURLResponse) {
        try await write(method, url, body: Optional<CodeHostEmptyBody>.none)
    }

    /// `write` decoded as `T` (the answer must have a body).
    func write<T: Decodable>(_ method: WriteMethod, _ url: URL, body: (some Encodable)?, as type: T.Type) async throws -> T {
        let (data, _) = try await write(method, url, body: body)
        return try Self.decode(type, from: data)
    }

    // MARK: - Pull request writes

    /// What a pull request write does with a refusal.
    struct RejectionRules: Sendable {
        /// A 409 means the head moved (a merge with an expected SHA):
        /// `CodePullRequestWriteError.headChanged`.
        var conflictIsHeadChange = false
        /// A 401 means the user may not do it (GitLab: approve or merge
        /// without the right), not a bad token: `.actionRejected`.
        var unauthorizedIsRejection = false
        /// A 403 means the user may not do this particular write (Azure
        /// DevOps: completing while bypassing policies without that
        /// permission), not a read-only token: `.actionRejected` with the
        /// host's message.
        var forbiddenIsRejection = false

        static let standard = RejectionRules()
    }

    /// `method url` with `body` as JSON for a pull request review, comment or
    /// merge: mapped like `write`, except that a refusal (400, 405, 406, 409,
    /// 422) is `CodePullRequestWriteError.actionRejected` with the host's
    /// message when it sent one (`hostMessage(in:)`), and `rules` may read a
    /// 409 or a 401 differently. Never logs the URL, the body or the message.
    func pullRequestWrite(_ method: WriteMethod, _ url: URL, body: (some Encodable)?,
                          rules: RejectionRules = .standard) async throws -> (Data, HTTPURLResponse) {
        var request = authenticatedRequest(url)
        request.httpMethod = method.rawValue
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw CodeHostError.invalidResponse
            }
        }
        let (data, response) = try await send(request)
        if let error = Self.pullRequestWriteError(for: response, data: data, rules: rules, now: now()) {
            let category = (error as? CodePullRequestWriteError)?.category ?? (error as? CodeHostError)?.category ?? "unknown"
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) \(method.rawValue, privacy: .public) review write failed: \(category, privacy: .public) (\(response.statusCode))")
            throw error
        }
        return (data, response)
    }

    /// `pullRequestWrite` without a body.
    func pullRequestWrite(_ method: WriteMethod, _ url: URL, rules: RejectionRules = .standard) async throws -> (Data, HTTPURLResponse) {
        try await pullRequestWrite(method, url, body: Optional<CodeHostEmptyBody>.none, rules: rules)
    }

    /// The error a pull request write's answer means, `nil` for a 2xx.
    static func pullRequestWriteError(for response: HTTPURLResponse, data: Data, rules: RejectionRules, now: Date) -> Error? {
        switch response.statusCode {
        case 409 where rules.conflictIsHeadChange:
            return CodePullRequestWriteError.headChanged
        case 401 where rules.unauthorizedIsRejection, 403 where rules.forbiddenIsRejection:
            return CodePullRequestWriteError.actionRejected(hostMessage: hostMessage(in: data))
        case 400, 405, 406, 409, 422:
            return CodePullRequestWriteError.actionRejected(hostMessage: hostMessage(in: data))
        default:
            return error(for: response, now: now)
        }
    }

    /// The host's reason in an error answer: GitHub `message` (+ each
    /// `errors[].message`), GitLab `message` (a string, a list or a field →
    /// messages object) or `error`, Azure DevOps `message`. One line, at most
    /// `CodePullRequestReviewLimits.hostMessageLength` characters; `nil` when
    /// there is none.
    static func hostMessage(in data: Data) -> String? {
        guard !data.isEmpty, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func texts(_ value: Any?) -> [String] {
            switch value {
            case let text as String:
                return [text]
            case let list as [Any]:
                return list.flatMap { texts($0) }
            case let map as [String: Any]:
                if let message = map["message"] as? String { return [message] }
                return map.keys.sorted().flatMap { key in texts(map[key]).map { "\(key) \($0)" } }
            default:
                return []
            }
        }
        var parts = texts(object["message"])
        if parts.isEmpty { parts = texts(object["error"]) }
        if let errors = object["errors"] as? [Any] {
            parts += errors.compactMap { item -> String? in
                if let text = item as? String { return text }
                return (item as? [String: Any])?["message"] as? String
            }
        }
        let text = parts
            .map { $0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return String(text.prefix(CodePullRequestReviewLimits.hostMessageLength))
    }

    /// The error a write's answer means: a read's (`error(for:now:)`), with
    /// the host refusing the action for the run's state as
    /// `.actionRejected`.
    static func writeError(for response: HTTPURLResponse, now: Date) -> CodeHostError? {
        switch response.statusCode {
        case 400, 409, 422:
            return .actionRejected
        default:
            return error(for: response, now: now)
        }
    }

    /// A GET of `url` with `headers`, marked so an intercepting protocol's
    /// own session refuses cross-origin redirects too (the token headers go
    /// with it).
    func authenticatedRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return CodeHostRedirectGuard.marked(request)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(request)
        } catch {
            throw CodeHostError.from(error)
        }
    }

    /// Throws the error a non-2xx answer means.
    private func check(_ response: HTTPURLResponse) throws {
        if let error = Self.error(for: response, now: now()) {
            // Never the URL: it names repositories (and the organization).
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) request failed: \(error.category, privacy: .public) (\(response.statusCode))")
            throw error
        }
    }

    // MARK: - Logs

    /// The most of a log kept (its end): a failing step's last lines are all
    /// Today reads, and a log can be many megabytes.
    static let maxLogBytes = 1_048_576

    /// `GET url` for a plain-text log, which the host may serve from another
    /// origin through a redirect (GitHub job and step logs: 302 to a
    /// pre-signed URL valid for one minute; a GitLab trace behind object
    /// storage). The authenticated request never follows a cross-origin
    /// redirect (`CodeHostRedirectGuard`): its `Location` (https only) is
    /// fetched with a request carrying none of `headers`, so the token never
    /// reaches that host. Returns at most the last `maxLogBytes`.
    func getLog(_ url: URL) async throws -> Data {
        let request = CodeHostRedirectGuard.markedExpectingRedirect(authenticatedRequest(url))
        let (data, response) = try await send(request)
        if (300..<400).contains(response.statusCode) {
            guard let target = Self.redirectTarget(response, from: url) else {
                Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) log redirect refused: not_https")
                throw CodeHostError.invalidResponse
            }
            return try await downloadPresigned(target)
        }
        try check(response)
        return data.suffix(Self.maxLogBytes)
    }

    /// The `Location` of a 3xx answer, resolved against `url`, when it is an
    /// https URL with a host (a pre-signed link is never plain http).
    static func redirectTarget(_ response: HTTPURLResponse, from url: URL) -> URL? {
        guard let raw = response.value(forHTTPHeaderField: "Location")?.trimmingCharacters(in: .whitespaces),
              let target = URL(string: raw, relativeTo: url)?.absoluteURL,
              target.scheme?.lowercased() == "https",
              let host = target.host, !host.isEmpty else { return nil }
        return target
    }

    /// GET of a pre-signed URL: no `Authorization`, `PRIVATE-TOKEN` or any
    /// other header of `headers`. An expired link (403, 404, 410) is
    /// `.notFound`.
    private func downloadPresigned(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        let (data, response) = try await send(request)
        switch response.statusCode {
        case 200..<300:
            return data.suffix(Self.maxLogBytes)
        case 403, 404, 410:
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) log download failed: expired (\(response.statusCode))")
            throw CodeHostError.notFound
        default:
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) log download failed: server (\(response.statusCode))")
            throw CodeHostError.server(statusCode: response.statusCode)
        }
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

/// No body (`CodeHostHTTPClient.write(_:_:)`).
struct CodeHostEmptyBody: Encodable, Sendable {}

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
