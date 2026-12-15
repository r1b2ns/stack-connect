import CryptoKit
import Foundation

/// The last answer of the feed reads a host asks clients to poll politely
/// (plan `code-repositories-and-feed.md`, phase 6: GitHub received events
/// and notifications): per URL and token, the body, its `ETag` (sent back as
/// `If-None-Match`, a 304 costs no rate limit) and the `X-Poll-Interval`
/// minimum (no call at all before it has passed). In memory only: the feed
/// refreshes in the foreground (on appear, pull to refresh), never in the
/// background.
final class CodeHostPollingCache: @unchecked Sendable {

    static let shared = CodeHostPollingCache()

    struct Entry: Equatable, Sendable {
        var etag: String?
        var data: Data
        /// Seconds the host asks to wait before the next read.
        var pollInterval: TimeInterval?
        var fetchedAt: Date
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    init() {}

    /// The key of `url` read with `headers`: the token's digest (never the
    /// token itself), then the URL.
    static func key(for url: URL, headers: [String: String]) -> String {
        "\(scope(of: headers))|\(url.absoluteString)"
    }

    /// The token's digest: every entry of one token starts with it.
    static func scope(of headers: [String: String]) -> String {
        let credential = headers["Authorization"] ?? headers["PRIVATE-TOKEN"] ?? ""
        let digest = SHA256.hash(data: Data(credential.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    func entry(_ key: String) -> Entry? {
        lock.withLock { entries[key] }
    }

    func store(_ entry: Entry, key: String) {
        lock.withLock { entries[key] = entry }
    }

    /// Forgets every answer read with `headers`' token: a write (mark read,
    /// read all, mute) changed what the next read returns.
    func invalidate(headers: [String: String]) {
        let prefix = Self.scope(of: headers) + "|"
        lock.withLock { entries = entries.filter { !$0.key.hasPrefix(prefix) } }
    }

    func removeAll() {
        lock.withLock { entries = [:] }
    }
}

/// Where a polled read's body came from.
enum CodeHostPolledSource: Equatable, Sendable {
    /// A 2xx answer.
    case network
    /// A 304: the cached body is still current.
    case notModified
    /// Asked before `X-Poll-Interval` had passed: no call, the cached body.
    case pollInterval
}

extension CodeHostHTTPClient {

    /// `GET url` honoring `cache`: before the last answer's `X-Poll-Interval`
    /// has passed the cached body is returned without a call; after it, the
    /// request carries `If-None-Match` with the last `ETag`, and a 304 returns
    /// the cached body. A 2xx answer replaces the entry.
    func getPolled(_ url: URL, cache: CodeHostPollingCache) async throws -> (Data, CodeHostPolledSource) {
        let key = CodeHostPollingCache.key(for: url, headers: headers)
        let date = now()
        let cached = cache.entry(key)
        if let cached, let interval = cached.pollInterval, date.timeIntervalSince(cached.fetchedAt) < interval {
            return (cached.data, .pollInterval)
        }
        var request = authenticatedRequest(url)
        if let etag = cached?.etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await send(request)
        let interval = Self.pollInterval(response)
        if response.statusCode == 304, var cached {
            cached.fetchedAt = date
            cached.pollInterval = interval ?? cached.pollInterval
            cache.store(cached, key: key)
            return (cached.data, .notModified)
        }
        if let error = Self.error(for: response, now: date) {
            Log.print.error("[CodeHosts] \(host.rawValue, privacy: .public) polled read failed: \(error.category, privacy: .public) (\(response.statusCode))")
            throw error
        }
        cache.store(CodeHostPollingCache.Entry(etag: response.value(forHTTPHeaderField: "ETag"), data: data,
                                               pollInterval: interval, fetchedAt: date), key: key)
        return (data, .network)
    }

    /// `getPolled` decoded as `T`.
    func getPolled<T: Decodable>(_ type: T.Type, from url: URL, cache: CodeHostPollingCache) async throws -> T {
        let (data, _) = try await getPolled(url, cache: cache)
        return try Self.decode(type, from: data)
    }

    /// `X-Poll-Interval` in seconds (GitHub: 60 by default, more under load).
    static func pollInterval(_ response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "X-Poll-Interval"),
              let seconds = TimeInterval(value.trimmingCharacters(in: .whitespaces)), seconds > 0 else { return nil }
        return seconds
    }
}
