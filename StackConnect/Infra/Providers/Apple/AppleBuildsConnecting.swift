import Foundation

/// The slice of `AppleAccountConnection` a paged build list needs: read the
/// builds of an app one page at a time and expire one. Lets the list
/// ViewModels (`AllBuildsViewModel`) be driven by a mock in tests.
protocol AppleBuildsConnecting {
    func fetchBuildsPage(
        appId: String,
        platform: String?,
        processingStates: [String]?,
        limit: Int,
        pageAfterResponse: Any?
    ) async throws -> AppleAccountConnection.BuildsPage

    func expireBuild(buildId: String) async throws
}

extension AppleAccountConnection: AppleBuildsConnecting {}
