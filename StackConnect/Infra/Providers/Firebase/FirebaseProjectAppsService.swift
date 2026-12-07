import Foundation
import APIProviderFirebase

/// Reads the apps of a Firebase project (iOS, Android and web, in parallel)
/// for the app list (`FirebaseAppListViewModel`) and the Remote Config rule
/// builder's "App" picker.
enum FirebaseProjectAppsService {

    /// The apps of every platform that answered, and the errors of those that didn't.
    struct Result {
        /// Sorted by platform (iOS, Android, web), then display name.
        var apps: [FirebaseAppModel]
        /// One error per platform that failed. One platform failing still
        /// lists the others: callers decide when a failure is fatal.
        var failures: [Error]

        /// Every platform failed: nothing could be read.
        var allFailed: Bool { failures.count == FirebaseProjectAppsService.platformCount }
    }

    static let platformCount = 3

    /// `GET` the iOS, Android and web apps of `projectId` (first 100 of each).
    static func fetchApps(provider: APIProviderFirebase, projectId: String) async -> Result {
        async let android = fetchAndroidApps(provider: provider, projectId: projectId)
        async let ios = fetchIosApps(provider: provider, projectId: projectId)
        async let web = fetchWebApps(provider: provider, projectId: projectId)
        let results = await [android, ios, web]

        var apps: [FirebaseAppModel] = []
        var failures: [Error] = []
        for result in results {
            switch result {
            case .success(let platformApps): apps.append(contentsOf: platformApps)
            case .failure(let error): failures.append(error)
            }
        }
        return Result(apps: sorted(apps), failures: failures)
    }

    /// iOS first, then Android, then web; by display name within a platform.
    static func sorted(_ apps: [FirebaseAppModel]) -> [FirebaseAppModel] {
        apps.sorted { a, b in
            if a.platform.sortOrder != b.platform.sortOrder {
                return a.platform.sortOrder < b.platform.sortOrder
            }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    // MARK: - Platforms

    private static func fetchAndroidApps(provider: APIProviderFirebase, projectId: String) async -> Swift.Result<[FirebaseAppModel], Error> {
        do {
            let response = try await provider.request(FirebaseAPI.v1beta1.projects.id(projectId).androidApps.get(pageSize: 100))
            return .success((response.apps ?? []).map { app in
                FirebaseAppModel(
                    id: app.appId ?? app.id,
                    displayName: app.displayName ?? app.packageName ?? "–",
                    appId: app.appId ?? "–",
                    platform: .android,
                    packageName: app.packageName,
                    state: app.state?.rawValue
                )
            })
        } catch {
            Log.print.error("[Firebase] Fetch Android apps failed: \(error.localizedDescription)")
            return .failure(error)
        }
    }

    private static func fetchIosApps(provider: APIProviderFirebase, projectId: String) async -> Swift.Result<[FirebaseAppModel], Error> {
        do {
            let response = try await provider.request(FirebaseAPI.v1beta1.projects.id(projectId).iosApps.get(pageSize: 100))
            return .success((response.apps ?? []).map { app in
                FirebaseAppModel(
                    id: app.appId ?? app.id,
                    displayName: app.displayName ?? app.bundleId ?? "–",
                    appId: app.appId ?? "–",
                    platform: .ios,
                    bundleId: app.bundleId,
                    state: app.state?.rawValue
                )
            })
        } catch {
            Log.print.error("[Firebase] Fetch iOS apps failed: \(error.localizedDescription)")
            return .failure(error)
        }
    }

    private static func fetchWebApps(provider: APIProviderFirebase, projectId: String) async -> Swift.Result<[FirebaseAppModel], Error> {
        do {
            let response = try await provider.request(FirebaseAPI.v1beta1.projects.id(projectId).webApps.get(pageSize: 100))
            return .success((response.apps ?? []).map { app in
                FirebaseAppModel(
                    id: app.appId ?? app.id,
                    displayName: app.displayName ?? "–",
                    appId: app.appId ?? "–",
                    platform: .web,
                    appUrls: app.appUrls,
                    state: app.state?.rawValue
                )
            })
        } catch {
            Log.print.error("[Firebase] Fetch Web apps failed: \(error.localizedDescription)")
            return .failure(error)
        }
    }
}
