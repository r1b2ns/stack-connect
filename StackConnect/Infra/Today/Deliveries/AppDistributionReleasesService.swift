import Foundation
import APIProviderFirebase

// MARK: - Model

/// One Firebase App Distribution release (plan `today.md` §14 item 9,
/// `docs/plans/assets/today-spike.md` §21). The signed download address is
/// never kept.
struct AppDistributionRelease: Codable, Hashable, Sendable {
    /// The last segment of `projects/{n}/apps/{app}/releases/{id}`.
    let id: String
    /// versionName / CFBundleShortVersionString.
    var displayVersion: String?
    /// versionCode / CFBundleVersion.
    var buildVersion: String?
    let createTime: Date
    var consoleURL: URL?
}

/// The recent releases of one Firebase app, as the delivery step stores them
/// (`delivery.appdistribution.<accountId>.<firebaseAppId>`). Removed by
/// `AccountCascadeDeleter`.
struct DeliveryAppDistributionReleases: Codable, Equatable, Sendable {
    static let limit = 10

    let accountId: String
    let appId: String
    /// Newest first.
    var releases: [AppDistributionRelease]
    var fetchedAt: Date

    static func storageId(accountId: String, appId: String) -> String {
        "delivery.appdistribution.\(accountId).\(appId)"
    }

    var storageId: String { Self.storageId(accountId: accountId, appId: appId) }

    /// The releases as the correlator reads them: available at `createTime`.
    func storeBuilds(appKey: String) -> [DeliveryStoreBuild] {
        releases.map { release in
            DeliveryStoreBuild(
                id: release.id, appKey: appKey, version: release.displayVersion, buildNumber: release.buildVersion,
                earliest: release.createTime, latest: release.createTime, state: .ready, consoleURL: release.consoleURL
            )
        }
    }
}

// MARK: - Service

@MainActor
protocol AppDistributionReleasesFetching {
    /// The latest releases of `firebaseAppId`, newest first. Throws
    /// `ProjectWidgetServiceError.needsGoogleAccess`, without calling
    /// Google, for a Google sign-in that has not granted `cloud-platform`.
    func releases(firebaseAppId: String, account: AccountModel) async throws -> [AppDistributionRelease]
}

enum AppDistributionError: Error, Equatable {
    /// The Firebase App ID has no project number ("1:<number>:ios:<hash>").
    case invalidAppId
}

/// `GET firebaseappdistribution.googleapis.com/v1/projects/{number}/apps/{appId}/releases`
/// (newest first, one page of `DeliveryAppDistributionReleases.limit`). The
/// API accepts only the `cloud-platform` scope: a service account has it; a
/// Google sign-in has it only after the incremental consent Remote Config
/// asks for. Today never asks for it (plan §11 default 5): without it the
/// releases are not read and App Distribution targets are simply not
/// matched.
@MainActor
struct AppDistributionReleasesService: AppDistributionReleasesFetching {

    nonisolated static let baseURL = URL(string: "https://firebaseappdistribution.googleapis.com")

    let keychain: KeyStorable
    var googleAuth: (any GoogleAuthServicing)?
    var providers: (any FirebaseProviderMaking)?

    func releases(firebaseAppId: String, account: AccountModel) async throws -> [AppDistributionRelease] {
        guard let projectNumber = Self.projectNumber(firebaseAppId: firebaseAppId) else { throw AppDistributionError.invalidAppId }
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw ProjectWidgetServiceError.noCredentials
        }
        let auth: any GoogleAuthServicing = googleAuth ?? GoogleAuthService.shared
        if let loginId = credentials.googleLoginId, !auth.hasGranted([GoogleOAuthScope.cloudPlatform], for: loginId) {
            throw ProjectWidgetServiceError.needsGoogleAccess
        }
        guard let provider = (providers ?? BackendEnvironment.firebaseProviders).makeProvider(credentials: credentials, tokens: auth) else {
            throw ProjectWidgetServiceError.noCredentials
        }
        let response = try await Self.fetch(provider: provider, projectNumber: projectNumber, appId: firebaseAppId)
        return Self.releases(from: response)
    }

    /// Off the main actor: the request is built where it is sent.
    nonisolated static func fetch(provider: APIProviderFirebase, projectNumber: String, appId: String) async throws -> AppDistributionReleasesResponse {
        try await provider.request(request(projectNumber: projectNumber, appId: appId))
    }

    /// The project number: the second segment of the Firebase App ID.
    static func projectNumber(firebaseAppId: String) -> String? {
        let segments = firebaseAppId.split(separator: ":")
        guard segments.count >= 4, segments[1].allSatisfy(\.isNumber) else { return nil }
        return String(segments[1])
    }

    nonisolated static func request(projectNumber: String, appId: String) -> Request<AppDistributionReleasesResponse> {
        Request(
            path: "v1/projects/\(projectNumber)/apps/\(appId)/releases",
            method: "GET",
            query: [("pageSize", "\(DeliveryAppDistributionReleases.limit)"), ("orderBy", "createTime desc")],
            customBaseURL: baseURL
        )
    }

    static func releases(from response: AppDistributionReleasesResponse) -> [AppDistributionRelease] {
        (response.releases ?? []).compactMap { raw in
            guard let name = raw.name, let id = name.split(separator: "/").last.map(String.init),
                  let createTime = raw.createTime.flatMap(parseTime) else { return nil }
            return AppDistributionRelease(
                id: id, displayVersion: raw.displayVersion, buildVersion: raw.buildVersion, createTime: createTime,
                consoleURL: raw.firebaseConsoleUri.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            )
        }
        .sorted { $0.createTime > $1.createTime }
    }

    /// RFC 3339 with up to nanoseconds ("2026-12-07T10:25:00.123456Z"): the
    /// fraction is cut to milliseconds, which `ISO8601DateFormatter` reads.
    static func parseTime(_ text: String) -> Date? {
        var value = text
        if let dot = value.firstIndex(of: "."),
           let end = value[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let fraction = value[value.index(after: dot)..<end].prefix(3)
            value = String(value[..<dot]) + "." + fraction.padding(toLength: 3, withPad: "0", startingAt: 0) + String(value[end...])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = value.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

/// The `releases.list` answer, as Google sends it.
struct AppDistributionReleasesResponse: Decodable, Sendable {
    struct Release: Decodable, Sendable {
        let name: String?
        let displayVersion: String?
        let buildVersion: String?
        let createTime: String?
        let firebaseConsoleUri: String?
    }

    let releases: [Release]?
    let nextPageToken: String?
}
