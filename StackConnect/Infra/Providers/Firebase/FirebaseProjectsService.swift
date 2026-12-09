import Foundation
import APIProviderFirebase

/// Reads every Firebase project of an account (all pages), within the
/// account's scope. Shared by the project list (`FirebaseProjectListViewModel`)
/// and the Projects feature's Firebase catalog (`LiveFirebaseProjectCatalog`).
enum FirebaseProjectsService {

    /// `GET` every project page (100 per page), mapped and kept only when the
    /// account allows it: a Google sign-in account is scoped to the
    /// project(s) picked in Add Account (`appsBundles` holds their project
    /// IDs; nil / empty ⇒ every project, as for service-account accounts).
    /// Sorted by display name.
    static func fetchAll(provider: APIProviderFirebase, account: AccountModel) async throws -> [FirebaseProjectModel] {
        var allProjects: [FirebaseProjectModel] = []
        var pageToken: String?

        repeat {
            let response = try await provider.request(
                FirebaseAPI.v1beta1.projects.get(pageSize: 100, pageToken: pageToken)
            )

            let mapped = (response.results ?? []).map { project in
                FirebaseProjectModel(
                    id: project.projectId ?? project.id,
                    displayName: project.displayName ?? project.projectId ?? "–",
                    projectId: project.projectId ?? "–",
                    projectNumber: project.projectNumber,
                    state: project.state?.rawValue,
                    hostingSite: project.resources?.hostingSite,
                    storageBucket: project.resources?.storageBucket,
                    realtimeDatabaseInstance: project.resources?.realtimeDatabaseInstance,
                    locationId: project.resources?.locationId
                )
            }

            allProjects.append(contentsOf: mapped.filter { account.allowsApp(bundleId: $0.projectId) })
            pageToken = response.nextPageToken
        } while pageToken != nil

        return allProjects.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}
