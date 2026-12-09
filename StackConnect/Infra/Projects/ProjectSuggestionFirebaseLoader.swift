import Foundation

/// Completes the Firebase part of a `ProjectSuggestionInventory` live:
/// Firebase projects are not persisted by the regular sync, and their apps
/// (the bundle IDs / package names the engine matches on) are only cached
/// by the Growth sync. Failures never throw: what is known stays, and a
/// project without apps only matches by name.
@MainActor
struct ProjectSuggestionFirebaseLoader {

    let catalog: FirebaseProjectCataloging

    /// `inventory` with each account's live project list (known apps kept).
    /// An account whose list fails keeps its stored projects.
    func withLiveProjects(_ inventory: ProjectSuggestionInventory, accounts: [AccountModel]) async -> ProjectSuggestionInventory {
        var inventory = inventory
        for account in accounts {
            do {
                let projects = try await catalog.projects(of: account)
                inventory.setFirebaseProjects(projects, accountId: account.id)
            } catch {
                Log.print.error("[ProjectSuggestions] Firebase projects failed: \(error.localizedDescription)")
            }
        }
        return inventory
    }

    /// `inventory` with the apps of every Firebase project of `accounts`
    /// whose apps are unknown, loaded live.
    func withApps(_ inventory: ProjectSuggestionInventory, accounts: [AccountModel]) async -> ProjectSuggestionInventory {
        var inventory = inventory
        for account in accounts {
            let projectIds = inventory.firebaseProjects
                .filter { $0.accountId == account.id && $0.apps.isEmpty }
                .map(\.projectId)
            guard !projectIds.isEmpty else { continue }
            do {
                let appsByProject = try await catalog.apps(of: account, projectIds: projectIds)
                for (projectId, apps) in appsByProject {
                    inventory.setFirebaseApps(apps, accountId: account.id, projectId: projectId)
                }
                Log.print.info("[ProjectSuggestions] Loaded the apps of \(appsByProject.count)/\(projectIds.count) Firebase projects")
            } catch {
                Log.print.error("[ProjectSuggestions] Firebase apps failed: \(error.localizedDescription)")
            }
        }
        return inventory
    }
}
