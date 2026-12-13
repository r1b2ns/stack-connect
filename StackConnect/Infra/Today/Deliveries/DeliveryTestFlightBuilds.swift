import Foundation

/// One TestFlight build, as the delivery step keeps it.
struct DeliveryTestFlightBuild: Codable, Hashable, Sendable {
    let id: String
    /// CFBundleVersion ("2041").
    var buildNumber: String?
    /// The pre-release version ("3.6.0").
    var version: String?
    /// `PROCESSING`, `FAILED`, `INVALID` or `VALID`.
    var processingState: String?
    var uploadedDate: Date?
    var platform: String?
    var iconUrl: String?
    var isExpired: Bool
    /// When a sync or a poll saw processing end; `nil` when the build was
    /// first seen already processed.
    var processedAt: Date?

    init(build: BuildModel, processedAt: Date? = nil) {
        id = build.id
        buildNumber = build.version
        version = build.marketingVersion
        processingState = build.processingState?.uppercased()
        uploadedDate = build.uploadedDate
        platform = build.platform
        iconUrl = build.iconUrl
        isExpired = build.isExpired
        self.processedAt = processedAt
    }

    var isProcessing: Bool { processingState == "PROCESSING" }

    /// The build for the correlator; `nil` without an upload date, expired
    /// or in a state it doesn't follow.
    func storeBuild(appKey: String) -> DeliveryStoreBuild? {
        guard let uploadedDate, !isExpired else { return nil }
        let state: DeliveryStoreBuild.State
        switch processingState {
        case "PROCESSING":        state = .processing
        case "VALID":             state = .ready
        case "FAILED", "INVALID": state = .failed
        default:                  return nil
        }
        return DeliveryStoreBuild(
            id: id, appKey: appKey, version: version, buildNumber: buildNumber,
            earliest: uploadedDate, latest: uploadedDate, state: state, processedAt: processedAt
        )
    }

    /// The same build as the app's other screens read it.
    var buildModel: BuildModel {
        BuildModel(id: id, version: buildNumber, marketingVersion: version, processingState: processingState,
                   uploadedDate: uploadedDate, iconUrl: iconUrl, platform: platform, isExpired: isExpired)
    }
}

/// The recent TestFlight builds of one App Store app a watched repository
/// delivers to (`delivery.testflight.<accountId>.<appId>`), written by the
/// sync's delivery step (`DeliveryTargetsSync`) and by Today's live refresh
/// of a processing build. Removed by `AccountCascadeDeleter`.
struct DeliveryTestFlightBuilds: Codable, Equatable, Sendable {
    /// Builds read per app (`sort=-uploadedDate`).
    static let limit = 10

    let accountId: String
    let appId: String
    /// Newest first, at most `limit`.
    var builds: [DeliveryTestFlightBuild]
    var fetchedAt: Date

    static func storageId(accountId: String, appId: String) -> String {
        "delivery.testflight.\(accountId).\(appId)"
    }

    var storageId: String { Self.storageId(accountId: accountId, appId: appId) }

    /// `fresh` (the store's answer) over `previous`: the store's newest
    /// `limit` builds; a build `previous` saw processing that is processed
    /// now gets `processedAt = now`; one already processed keeps its
    /// `processedAt`.
    static func merged(fresh: [BuildModel], previous: DeliveryTestFlightBuilds?, accountId: String, appId: String,
                       now: Date) -> DeliveryTestFlightBuilds {
        let known = Dictionary((previous?.builds ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newest = fresh
            .sorted { ($0.uploadedDate ?? .distantPast, $0.id) > ($1.uploadedDate ?? .distantPast, $1.id) }
            .prefix(limit)
        let builds = newest.map { build -> DeliveryTestFlightBuild in
            var entry = DeliveryTestFlightBuild(build: build)
            if let old = known[build.id] {
                entry.processedAt = old.isProcessing && !entry.isProcessing ? now : old.processedAt
            }
            return entry
        }
        return DeliveryTestFlightBuilds(accountId: accountId, appId: appId, builds: builds, fetchedAt: now)
    }

    func storeBuilds(appKey: String) -> [DeliveryStoreBuild] {
        builds.compactMap { $0.storeBuild(appKey: appKey) }
    }
}

// MARK: - Fetching

@MainActor
protocol DeliveryBuildsFetching {
    /// The app's latest builds (`sort=-uploadedDate`, `include=preReleaseVersion`).
    func recentBuilds(appId: String, account: AccountModel) async throws -> [BuildModel]
}

/// The App Store Connect builds call (the Rust core's `GET /v1/builds?filter[app]=…&sort=-uploadedDate`
/// with the pre-release version included, first page only), with the
/// account's stored key.
@MainActor
struct DeliveryBuildsService: DeliveryBuildsFetching {
    let keychain: KeyStorable

    func recentBuilds(appId: String, account: AccountModel) async throws -> [BuildModel] {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw ProjectWidgetServiceError.noCredentials
        }
        // One page: the Rust core's `fetchBuilds` follows every `links.next`
        // (its `limit` is the page size), which read every build of the app
        // in pages of `limit` on each sync.
        let page = try await AppleAccountConnection(credentials: credentials).fetchBuildsPage(
            appId: appId, platform: nil, limit: DeliveryTestFlightBuilds.limit, pageAfterResponse: nil
        )
        return page.builds
    }
}
