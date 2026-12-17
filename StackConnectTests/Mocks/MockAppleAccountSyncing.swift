import Foundation
import StackProtocols
import StackCoreRust    // BlobStore
@testable import StackConnect

final class MockAppleAccountSyncing: AppleAccountSyncing, @unchecked Sendable {

    var apps: [StackProtocols.AppInfo] = []
    var iconUrls: [String: String] = [:]
    var versions: [String: [AppStoreVersionModel]] = [:]
    var reviews: [String: [CustomerReviewModel]] = [:]
    var phasedReleases: [String: PhasedReleaseModel] = [:]
    var builds: [String: [BuildModel]] = [:]
    var certificates: [CertificateModel] = []
    var profiles: [ProvisioningProfileModel] = []
    /// When set, `fetchCertificates()` throws this.
    var signingError: Error?
    /// When set, `fetchApps()` throws this instead of returning `apps`.
    var fetchAppsError: Error?
    /// When set, `validateCredentials()` throws this instead of succeeding.
    var validateCredentialsError: Error?
    /// When set, `validateCredentials()` waits for it to open (a slow leg).
    var validateGate: AsyncGate?

    private(set) var validateCredentialsCount = 0
    private(set) var fetchedAppListCount = 0
    private(set) var fetchedVersionsForAppIds: [String] = []
    private(set) var fetchedIconForAppIds: [String] = []
    private(set) var fetchedReviewsForAppIds: [String] = []
    /// The `limit` of every `fetchRecentReviews` call, in call order.
    private(set) var fetchedReviewLimits: [Int] = []
    private(set) var fetchedPhasedForVersionIds: [String] = []
    private(set) var fetchedBuildsForAppIds: [String] = []
    private(set) var fetchedCertificatesCount = 0

    private let lock = NSLock()

    func validateCredentials() async throws {
        // Like a Rust core call: ignores cancellation until the gate opens.
        if let validateGate { await validateGate.wait() }
        lock.lock(); defer { lock.unlock() }
        validateCredentialsCount += 1
        if let validateCredentialsError { throw validateCredentialsError }
    }

    func fetchApps() async throws -> [StackProtocols.AppInfo] {
        lock.lock(); defer { lock.unlock() }
        fetchedAppListCount += 1
        if let fetchAppsError { throw fetchAppsError }
        return apps
    }

    /// Mirrors flag-OFF parity: ignores `store` and returns the canned apps
    /// exactly like `fetchApps()` (same error + counter behavior).
    func syncApps(accountId: String, store: BlobStore) async throws -> [StackProtocols.AppInfo] {
        try await fetchApps()
    }

    func fetchIconUrl(appId: String) async -> String? {
        lock.lock(); defer { lock.unlock() }
        fetchedIconForAppIds.append(appId)
        return iconUrls[appId]
    }

    func fetchAppStoreVersions(appId: String, limit: Int) async throws -> [AppStoreVersionModel] {
        lock.lock(); defer { lock.unlock() }
        fetchedVersionsForAppIds.append(appId)
        return Array((versions[appId] ?? []).prefix(limit))
    }

    func fetchRecentReviews(appId: String, limit: Int) async throws -> [CustomerReviewModel] {
        lock.lock(); defer { lock.unlock() }
        fetchedReviewsForAppIds.append(appId)
        fetchedReviewLimits.append(limit)
        return Array((reviews[appId] ?? []).prefix(limit))
    }

    func fetchPhasedRelease(versionId: String) async throws -> PhasedReleaseModel? {
        lock.lock(); defer { lock.unlock() }
        fetchedPhasedForVersionIds.append(versionId)
        return phasedReleases[versionId]
    }

    func fetchBuilds(appId: String, limit: Int) async throws -> [BuildModel] {
        lock.lock(); defer { lock.unlock() }
        fetchedBuildsForAppIds.append(appId)
        return Array((builds[appId] ?? []).prefix(limit))
    }

    func fetchCertificates() async throws -> [CertificateModel] {
        lock.lock(); defer { lock.unlock() }
        fetchedCertificatesCount += 1
        if let signingError { throw signingError }
        return certificates
    }

    func fetchProfiles() async throws -> [ProvisioningProfileModel] {
        lock.lock(); defer { lock.unlock() }
        return profiles
    }
}
