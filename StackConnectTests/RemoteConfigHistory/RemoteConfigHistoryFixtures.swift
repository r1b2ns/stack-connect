import APIProviderFirebase
import Foundation
@testable import StackConnect

/// A history served from memory: versions in pages, a template per version.
final class StubRemoteConfigHistory: RemoteConfigHistoryFetching, @unchecked Sendable {

    private let lock = NSLock()
    /// One entry per page.
    private var pages: [[RemoteConfigVersionInfo]]
    private var templates: [String: String]
    private var _pageErrors: [Int: Error] = [:]
    private var _snapshotErrors: [String: Error] = [:]
    private var _pageRequests: [Int] = []
    private var _snapshotRequests: [String] = []

    init(pages: [[RemoteConfigVersionInfo]], templates: [String: String] = [:]) {
        self.pages = pages
        self.templates = templates
    }

    /// Fails the page at that position, from 0.
    var pageErrors: [Int: Error] {
        get { lock.withLock { _pageErrors } }
        set { lock.withLock { _pageErrors = newValue } }
    }

    var snapshotErrors: [String: Error] {
        get { lock.withLock { _snapshotErrors } }
        set { lock.withLock { _snapshotErrors = newValue } }
    }

    var pageRequests: [Int] { lock.withLock { _pageRequests } }
    var snapshotRequests: [String] { lock.withLock { _snapshotRequests } }

    func setPages(_ pages: [[RemoteConfigVersionInfo]]) {
        lock.withLock { self.pages = pages }
    }

    func versions(pageToken: String?) async throws -> RemoteConfigVersionPage {
        let position = pageToken.flatMap(Int.init) ?? 0
        return try lock.withLock {
            _pageRequests.append(position)
            if let error = _pageErrors[position] { throw error }
            return RemoteConfigVersionPage(versions: pages.indices.contains(position) ? pages[position] : [],
                                           nextPageToken: position + 1 < pages.count ? String(position + 1) : nil)
        }
    }

    func snapshot(of version: RemoteConfigVersionInfo) async throws -> RemoteConfigSnapshot {
        let json = try lock.withLock {
            _snapshotRequests.append(version.number)
            if let error = _snapshotErrors[version.number] { throw error }
            return templates[version.number] ?? "{}"
        }
        return try RemoteConfigSnapshot(info: version, data: Data(json.utf8))
    }
}

@MainActor
enum RemoteConfigHistoryFixtures {

    static let project = FirebaseProjectModel(id: "trailhead-demo", displayName: "Trailhead", projectId: "trailhead-demo")
    static let account = AccountModel(id: FakeDataSeeder.AccountID.northwindFirebase, name: "Northwind Labs", providerType: .firebase)

    static func keychain() -> MockKeyStorable {
        let keychain = MockKeyStorable()
        FakeDataSeeder.writeCredentials(into: keychain)
        return keychain
    }

    static func store(_ service: (any RemoteConfigHistoryFetching)?, analytics: MockAnalyticsTracker = MockAnalyticsTracker(),
                      keychain: MockKeyStorable? = nil) -> RemoteConfigHistoryStore {
        RemoteConfigHistoryStore(project: project, account: account, service: service, keychain: keychain ?? self.keychain(),
                                 analytics: analytics, googleAuth: MockGoogleAuthService())
    }

    nonisolated static func versions(_ numbers: [Int]) -> [RemoteConfigVersionInfo] {
        numbers.map { RemoteConfigVersionInfo(number: String($0)) }
    }

    /// `{"parameters": {"p": {"defaultValue": {"value": value}}}}`
    nonisolated static func template(_ value: String) -> String {
        #"{"parameters": {"p": {"defaultValue": {"value": "\#(value)"}}}}"#
    }

    nonisolated static func httpError(_ status: Int, _ json: String = "{}") -> APIProviderFirebase.Error {
        .requestFailure(status, try? JSONDecoder().decode(ErrorResponse.self, from: Data(json.utf8)),
                        URL(string: "https://firebaseremoteconfig.googleapis.com/v1/projects/trailhead-demo/remoteConfig"))
    }
}
