import Foundation
@testable import StackConnect

/// In-memory `AppleBuildsConnecting`: serves `builds` newest first, filtered by
/// platform, in pages whose token is the next offset (like the fake data
/// provider). Every page request is recorded.
final class MockAppleBuildsConnection: AppleBuildsConnecting, @unchecked Sendable {

    struct PageRequest: Equatable {
        let platform: String?
        let limit: Int
        let token: String?
    }

    /// Every build the "server" holds.
    var builds: [BuildModel] = []
    /// Thrown by `fetchBuildsPage` when set.
    var fetchError: Error?
    /// Thrown by `expireBuild` when set.
    var expireError: Error?

    private let lock = NSLock()
    private var _pageRequests: [PageRequest] = []
    private var _expiredIds: [String] = []

    var pageRequests: [PageRequest] { lock.withLock { _pageRequests } }
    var expiredIds: [String] { lock.withLock { _expiredIds } }

    func fetchBuildsPage(
        appId: String,
        platform: String?,
        processingStates: [String]?,
        limit: Int,
        pageAfterResponse: Any?
    ) async throws -> AppleAccountConnection.BuildsPage {
        let token = pageAfterResponse as? String
        lock.withLock { _pageRequests.append(PageRequest(platform: platform, limit: limit, token: token)) }
        if let fetchError { throw fetchError }

        let all = builds
            .filter { platform == nil || $0.platform == platform }
            .sorted { ($0.uploadedDate ?? .distantPast) > ($1.uploadedDate ?? .distantPast) }
        let offset = token.flatMap(Int.init) ?? 0
        let page = Array(all.dropFirst(offset).prefix(limit))
        let next = offset + page.count < all.count ? String(offset + page.count) : nil
        return AppleAccountConnection.BuildsPage(builds: page, hasNextPage: next != nil, rawResponse: next)
    }

    func expireBuild(buildId: String) async throws {
        lock.withLock { _expiredIds.append(buildId) }
        if let expireError { throw expireError }
    }
}
