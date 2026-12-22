import APIProviderFirebase
import Foundation

// MARK: - Contract

/// One page of the version list, newest first.
struct RemoteConfigVersionPage: Sendable {
    let versions: [RemoteConfigVersionInfo]
    /// `nil` on the last page.
    let nextPageToken: String?
}

/// Reads the published versions of a project's Remote Config. It only reads:
/// nothing here can publish.
protocol RemoteConfigHistoryFetching: Sendable {
    func versions(pageToken: String?) async throws -> RemoteConfigVersionPage
    /// The content of `version`, from memory when it was read before.
    func snapshot(of version: RemoteConfigVersionInfo) async throws -> RemoteConfigSnapshot
}

enum RemoteConfigHistoryError: Error, Equatable {
    case noCredentials
    /// Firebase no longer keeps this version (300 versions, 90 days).
    case versionExpired(String)
}

// MARK: - Service

/// `RemoteConfigHistoryFetching` over the Remote Config REST API, for one
/// account and project.
///
/// A published version never changes, so the ones read stay in memory (never
/// on disk: templates and authors' emails are sensitive) for as long as the
/// history is open.
actor RemoteConfigHistoryService: RemoteConfigHistoryFetching {

    static let pageSize = 25
    /// How many versions stay in memory.
    static let cacheLimit = 20

    private let provider: APIProviderFirebase
    private let projectId: String
    /// The most recently used last.
    private var cache: [RemoteConfigSnapshot] = []

    init(provider: APIProviderFirebase, projectId: String) {
        self.provider = provider
        self.projectId = projectId
    }

    func versions(pageToken: String?) async throws -> RemoteConfigVersionPage {
        let endpoint = FirebaseAPI.v1.remoteConfig(projectId: projectId).listVersions(pageSize: Self.pageSize, pageToken: pageToken)
        let response = try await provider.request(endpoint)
        return RemoteConfigVersionPage(
            versions: (response.versions ?? []).compactMap(RemoteConfigVersionInfo.init),
            nextPageToken: response.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    func snapshot(of version: RemoteConfigVersionInfo) async throws -> RemoteConfigSnapshot {
        if let index = cache.firstIndex(where: { $0.info.number == version.number }) {
            let snapshot = cache.remove(at: index)
            cache.append(snapshot)
            return snapshot
        }
        let endpoint = FirebaseAPI.v1.remoteConfig(projectId: projectId).get(versionNumber: version.number)
        let snapshot: RemoteConfigSnapshot
        do {
            snapshot = try RemoteConfigSnapshot(info: version, data: try await provider.requestData(endpoint))
        } catch APIProviderFirebase.Error.requestFailure(404, _, _) {
            throw RemoteConfigHistoryError.versionExpired(version.number)
        } catch is DecodingError {
            // Without its body: the template must not reach a log or a report.
            throw APIProviderFirebase.Error.unknownResponseType
        }
        cache.removeAll { $0.info.number == version.number }
        cache.append(snapshot)
        if cache.count > Self.cacheLimit { cache.removeFirst() }
        return snapshot
    }
}
