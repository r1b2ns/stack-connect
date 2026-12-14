import Foundation
import StackProtocols
@testable import StackConnect

/// In-memory Google Play connection implementing every seam the Play screens use
/// (`GooglePlayAccountConnecting`, the public icon lookup, the edit-based
/// app-content reads and the reviews). Each call runs its handler, so a test can return canned data,
/// throw, or inspect the caller while it is suspended mid-call (e.g. to assert
/// the cached data is already on screen). Calls are counted and their arguments
/// recorded; `credentials` records what the factory was given.
final class MockGooglePlayAccountConnection: GooglePlayAccountConnecting,
    GooglePlayAppIconFetching,
    GooglePlayAppDetailsFetching,
    GooglePlayStoreListingsFetching,
    GooglePlayTracksFetching,
    GooglePlayReleaseSummariesFetching,
    GooglePlayBundlesFetching,
    GooglePlayReleaseManaging,
    GooglePlayReviewsConnecting,
    @unchecked Sendable {

    /// Arguments of one `applyReleaseChange` call.
    struct ReleaseChangeRequest: Equatable {
        let packageName: String
        let track: String
        let change: GooglePlayReleaseChange
        let options: GooglePlayCommitOptions
    }

    /// Arguments of one `fetchCustomerReviewsPage` call.
    struct ReviewsPageRequest: Equatable {
        let packageName: String
        let filterRating: Int?
        let limit: Int
        let pageToken: String?
    }

    /// What `validateCredentials()` does. Defaults to success.
    var validateHandler: @Sendable () async throws -> Void = {}

    /// What `fetchApps()` does. Defaults to an empty list.
    var fetchAppsHandler: @Sendable () async throws -> [StackProtocols.AppInfo] = { [] }

    /// What `fetchIconUrl(packageName:)` does. Defaults to "no public icon".
    var fetchIconUrlHandler: @Sendable (String) async -> String? = { _ in nil }

    /// What `fetchAppDetails(packageName:)` does. Defaults to empty details.
    var fetchAppDetailsHandler: @Sendable (String) async throws -> GooglePlayAppDetailsModel = {
        GooglePlayAppDetailsModel(packageName: $0)
    }

    /// What `fetchStoreListings(packageName:)` does. Defaults to no listing.
    var fetchStoreListingsHandler: @Sendable (String) async throws -> [GooglePlayStoreListingModel] = { _ in [] }

    /// What `fetchTracks(packageName:)` does. Defaults to no track.
    var fetchTracksHandler: @Sendable (String) async throws -> [GooglePlayTrackModel] = { _ in [] }

    /// What `fetchReleaseSummaries(packageName:track:)` does. Defaults to no release.
    var fetchReleaseSummariesHandler: @Sendable (String, String) async throws -> [GooglePlayReleaseSummaryModel] = { _, _ in [] }

    /// What `fetchBundles(packageName:)` does. Defaults to no bundle.
    var fetchBundlesHandler: @Sendable (String) async throws -> [GooglePlayBundleModel] = { _ in [] }

    /// What `applyReleaseChange(...)` does. Defaults to an empty committed track.
    var applyReleaseChangeHandler: @Sendable (ReleaseChangeRequest) async throws -> GooglePlayTrackModel = {
        GooglePlayTrackModel(track: $0.track, releases: [])
    }

    /// What `fetchCustomerReviewsPage(...)` does. Defaults to an empty last page.
    var fetchReviewsPageHandler: @Sendable (ReviewsPageRequest) async throws -> CustomerReviewsPageModel = { _ in
        CustomerReviewsPageModel(reviews: [], nextPageToken: nil)
    }

    /// What `replyToReview(reviewId:body:)` does. Defaults to Google's upsert
    /// shape: the reply carries the review id and no state.
    var replyHandler: @Sendable (String, String) async throws -> CustomerReviewResponseModel = { reviewId, body in
        CustomerReviewResponseModel(id: reviewId, body: body, state: nil, date: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private let lock = NSLock()
    private var _validateCallCount = 0
    private var _fetchAppsCallCount = 0
    private var _iconRequests: [String] = []
    private var _iconFetchesInFlight = 0
    private var _maxIconFetchesInFlight = 0
    private var _appDetailsRequests: [String] = []
    private var _storeListingsRequests: [String] = []
    private var _tracksRequests: [String] = []
    private var _releaseSummaryRequests: [(packageName: String, track: String)] = []
    private var _summaryFetchesInFlight = 0
    private var _maxSummaryFetchesInFlight = 0
    private var _reviewsPageRequests: [ReviewsPageRequest] = []
    private var _replies: [(reviewId: String, body: String)] = []
    private var _bundlesRequests: [String] = []
    private var _releaseChanges: [ReleaseChangeRequest] = []
    private var _credentials: [GooglePlayCredentials] = []

    var validateCallCount: Int { lock.withLock { _validateCallCount } }
    var fetchAppsCallCount: Int { lock.withLock { _fetchAppsCallCount } }
    /// Package names passed to `fetchIconUrl`, in call order.
    var iconRequests: [String] { lock.withLock { _iconRequests } }
    /// Most `fetchIconUrl` calls that were running at the same time.
    var maxIconFetchesInFlight: Int { lock.withLock { _maxIconFetchesInFlight } }
    var appDetailsRequests: [String] { lock.withLock { _appDetailsRequests } }
    var storeListingsRequests: [String] { lock.withLock { _storeListingsRequests } }
    var tracksRequests: [String] { lock.withLock { _tracksRequests } }
    var reviewsPageRequests: [ReviewsPageRequest] { lock.withLock { _reviewsPageRequests } }
    /// `(packageName, track)` of every `fetchReleaseSummaries` call, in call order.
    var releaseSummaryRequests: [(packageName: String, track: String)] { lock.withLock { _releaseSummaryRequests } }
    /// Most `fetchReleaseSummaries` calls that were running at the same time.
    var maxSummaryFetchesInFlight: Int { lock.withLock { _maxSummaryFetchesInFlight } }
    var replies: [(reviewId: String, body: String)] { lock.withLock { _replies } }
    var bundlesRequests: [String] { lock.withLock { _bundlesRequests } }
    /// Every `applyReleaseChange` call, in call order.
    var releaseChanges: [ReleaseChangeRequest] { lock.withLock { _releaseChanges } }
    var credentials: [GooglePlayCredentials] { lock.withLock { _credentials } }

    /// Every edit-based read (app details, listings, tracks) made so far.
    var editBasedReadCount: Int {
        lock.withLock { _appDetailsRequests.count + _storeListingsRequests.count + _tracksRequests.count }
    }

    /// Factory closure for the ViewModels' `connectionFactory` parameters: records
    /// the credentials and hands back this mock.
    func factory(_ credentials: GooglePlayCredentials) -> any GooglePlayAccountConnecting {
        record(credentials)
        return self
    }

    /// Same as `factory`, typed for the app list (listing + icon lookup).
    func appListFactory(_ credentials: GooglePlayCredentials) -> any GooglePlayAppListConnecting {
        record(credentials)
        return self
    }

    /// Same as `factory`, typed for the app-details seam.
    func appDetailsFactory(_ credentials: GooglePlayCredentials) -> any GooglePlayAppDetailsFetching {
        record(credentials)
        return self
    }

    /// Same as `factory`, typed for the store-listings seam.
    func storeListingsFactory(_ credentials: GooglePlayCredentials) -> any GooglePlayStoreListingsFetching {
        record(credentials)
        return self
    }

    /// Same as `factory`, typed for the tracks seam.
    func tracksFactory(_ credentials: GooglePlayCredentials) -> any GooglePlayTracksFetching {
        record(credentials)
        return self
    }

    /// Same as `factory`, typed for the background sync leg (edit-free seams,
    /// plus the track read of the rollout alerts).
    func syncFactory(_ credentials: GooglePlayCredentials) -> any GooglePlayReleaseAlertsSyncConnecting {
        record(credentials)
        return self
    }

    /// Same as `factory`, typed for the release write flows.
    func releaseWriteFactory(_ credentials: GooglePlayCredentials) -> any GooglePlayReleaseWriteConnecting {
        record(credentials)
        return self
    }

    private func record(_ credentials: GooglePlayCredentials) {
        lock.withLock { _credentials.append(credentials) }
    }

    // MARK: - GooglePlayAccountConnecting

    func validateCredentials() async throws {
        lock.withLock { _validateCallCount += 1 }
        try await validateHandler()
    }

    func fetchApps() async throws -> [StackProtocols.AppInfo] {
        lock.withLock { _fetchAppsCallCount += 1 }
        return try await fetchAppsHandler()
    }

    // MARK: - App icon

    func fetchIconUrl(packageName: String) async -> String? {
        lock.withLock {
            _iconRequests.append(packageName)
            _iconFetchesInFlight += 1
            _maxIconFetchesInFlight = max(_maxIconFetchesInFlight, _iconFetchesInFlight)
        }
        let iconUrl = await fetchIconUrlHandler(packageName)
        lock.withLock { _iconFetchesInFlight -= 1 }
        return iconUrl
    }

    // MARK: - App content

    func fetchAppDetails(packageName: String) async throws -> GooglePlayAppDetailsModel {
        lock.withLock { _appDetailsRequests.append(packageName) }
        return try await fetchAppDetailsHandler(packageName)
    }

    func fetchStoreListings(packageName: String) async throws -> [GooglePlayStoreListingModel] {
        lock.withLock { _storeListingsRequests.append(packageName) }
        return try await fetchStoreListingsHandler(packageName)
    }

    func fetchTracks(packageName: String) async throws -> [GooglePlayTrackModel] {
        lock.withLock { _tracksRequests.append(packageName) }
        return try await fetchTracksHandler(packageName)
    }

    // MARK: - Release summaries (no edit)

    func fetchReleaseSummaries(packageName: String, track: String) async throws -> [GooglePlayReleaseSummaryModel] {
        lock.withLock {
            _releaseSummaryRequests.append((packageName, track))
            _summaryFetchesInFlight += 1
            _maxSummaryFetchesInFlight = max(_maxSummaryFetchesInFlight, _summaryFetchesInFlight)
        }
        defer { lock.withLock { _summaryFetchesInFlight -= 1 } }
        return try await fetchReleaseSummariesHandler(packageName, track)
    }

    // MARK: - Bundles and release writes

    func fetchBundles(packageName: String) async throws -> [GooglePlayBundleModel] {
        lock.withLock { _bundlesRequests.append(packageName) }
        return try await fetchBundlesHandler(packageName)
    }

    func applyReleaseChange(
        packageName: String,
        track: String,
        change: GooglePlayReleaseChange,
        options: GooglePlayCommitOptions
    ) async throws -> GooglePlayTrackModel {
        let request = ReleaseChangeRequest(packageName: packageName, track: track, change: change, options: options)
        lock.withLock { _releaseChanges.append(request) }
        return try await applyReleaseChangeHandler(request)
    }

    // MARK: - Reviews

    func fetchCustomerReviewsPage(
        packageName: String,
        filterRating: Int?,
        limit: Int,
        pageToken: String?
    ) async throws -> CustomerReviewsPageModel {
        let request = ReviewsPageRequest(packageName: packageName, filterRating: filterRating, limit: limit, pageToken: pageToken)
        lock.withLock { _reviewsPageRequests.append(request) }
        return try await fetchReviewsPageHandler(request)
    }

    func replyToReview(reviewId: String, body: String) async throws -> CustomerReviewResponseModel {
        lock.withLock { _replies.append((reviewId, body)) }
        return try await replyHandler(reviewId, body)
    }
}

/// In-memory `GooglePlayAppAccessChecking` for the manual "add app" flow.
final class MockGooglePlayAppAccessChecker: GooglePlayAppAccessChecking, @unchecked Sendable {

    /// Error `verifyAccess(packageName:)` throws; `nil` means access is granted.
    var error: Error?

    private let lock = NSLock()
    private var _checkedPackageNames: [String] = []

    var checkedPackageNames: [String] { lock.withLock { _checkedPackageNames } }

    func verifyAccess(packageName: String) async throws {
        lock.withLock { _checkedPackageNames.append(packageName) }
        if let error { throw error }
    }
}
