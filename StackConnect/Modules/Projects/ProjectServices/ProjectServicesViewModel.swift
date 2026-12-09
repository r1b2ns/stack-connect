import Combine
import Foundation

// MARK: - Protocol

@MainActor
protocol ProjectServicesViewModelProtocol: ObservableObject {
    var uiState: ProjectServicesUiState { get set }
    /// Reads the project and resolves its links from storage, then loads the
    /// linked Firebase accounts' projects live and resolves again.
    func load() async
    /// Saves the name typed in the field (trimmed); an empty name is reverted.
    func commitName() async
    func setColor(_ color: ProjectColor) async
    func removeLink(_ info: ProjectLinkInfo) async
    func deleteProject() async
}

// MARK: - UiState

/// The links of one service, a section of the screen.
struct ProjectServicesSection: Identifiable, Hashable {
    let service: ProjectLinkService
    var links: [ProjectLinkInfo]

    var id: ProjectLinkService { service }
}

struct ProjectServicesUiState {
    let projectId: UUID
    var project: ProjectModel?
    /// The name field (committed on submit).
    var name = ""
    var color: ProjectColor = .blue
    var sections: [ProjectServicesSection] = []
    var hasLoaded = false
    /// Firebase projects are loading live (the stored ids show meanwhile).
    var isRefreshing = false
    var errorMessage: String?
    var toastMessage: ToastMessage?
    /// The project was deleted: the view leaves the screen.
    var isDeleted = false

    init(projectId: UUID) {
        self.projectId = projectId
    }

    var title: String {
        project?.name ?? String(localized: "Project", comment: "Project services: navigation title while the project loads.")
    }

    /// The project is gone (deleted elsewhere).
    var isMissing: Bool { hasLoaded && project == nil }

    var linkCount: Int {
        sections.reduce(0) { $0 + $1.links.count }
    }

    /// Groups `infos` by service, in `ProjectLinkService` order, keeping
    /// the link order inside a service.
    static func sections(from infos: [ProjectLinkInfo]) -> [ProjectServicesSection] {
        ProjectLinkService.allCases.compactMap { service in
            let links = infos.filter { $0.service == service }
            return links.isEmpty ? nil : ProjectServicesSection(service: service, links: links)
        }
    }
}

// MARK: - Implementation

@MainActor
final class ProjectServicesViewModel: ProjectServicesViewModelProtocol {

    @Published var uiState: ProjectServicesUiState

    private let store: ProjectStoring
    private let resolver: ProjectLinkResolving
    private let firebaseCatalog: FirebaseProjectCataloging
    private var catalog = FirebaseCatalog.empty
    private var cancellables = Set<AnyCancellable>()

    init(
        projectId: UUID,
        store: ProjectStoring? = nil,
        resolver: ProjectLinkResolving? = nil,
        firebaseCatalog: FirebaseProjectCataloging? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.uiState = ProjectServicesUiState(projectId: projectId)
        self.store = store ?? ProjectStore.live()
        self.resolver = resolver ?? ProjectLinkResolver(storage: SwiftDataStorable.shared)
        self.firebaseCatalog = firebaseCatalog ?? LiveFirebaseProjectCatalog()

        // Links added from the wizard, or removed by an account deletion.
        notificationCenter.publisher(for: .projectsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reload() }
            }
            .store(in: &cancellables)
        // A deleted account takes its apps with it.
        notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reload() }
            }
            .store(in: &cancellables)
    }

    func load() async {
        await reload()
        await loadFirebaseProjects()
    }

    /// Storage only (plus the Firebase projects already loaded).
    private func reload() async {
        guard !uiState.isDeleted else { return }
        do {
            let project = try await store.project(id: uiState.projectId)
            uiState.project = project
            if let project {
                uiState.name = project.name
                uiState.color = project.colorKey
                await resolve(project)
            } else {
                uiState.sections = []
            }
        } catch {
            Log.print.error("[ProjectServices] Load failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
        }
        uiState.hasLoaded = true
    }

    private func resolve(_ project: ProjectModel) async {
        let infos = await resolver.resolve(project.links, firebase: catalog)
        uiState.sections = ProjectServicesUiState.sections(from: infos)
    }

    private func loadFirebaseProjects() async {
        guard let project = uiState.project else { return }
        let accounts = await resolver.firebaseAccounts(in: project.links)
        guard !accounts.isEmpty else { return }
        uiState.isRefreshing = true
        for account in accounts {
            do {
                catalog.setLive(try await firebaseCatalog.projects(of: account), accountId: account.id)
            } catch {
                // Offline or signed out: the stored ids keep showing.
                Log.print.error("[ProjectServices] Firebase projects failed: \(error.localizedDescription)")
            }
        }
        uiState.isRefreshing = false
        if let project = uiState.project {
            await resolve(project)
        }
    }

    // MARK: - Editing

    func commitName() async {
        guard let project = uiState.project, !uiState.isDeleted else { return }
        let trimmed = uiState.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            uiState.name = project.name
            return
        }
        guard trimmed != project.name else { return }
        do {
            try await store.rename(id: project.id, to: trimmed)
            uiState.project?.name = trimmed
            uiState.name = trimmed
        } catch {
            Log.print.error("[ProjectServices] Rename failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
            uiState.name = project.name
        }
    }

    func setColor(_ color: ProjectColor) async {
        guard let project = uiState.project, project.colorKey != color else { return }
        uiState.color = color
        do {
            try await store.setColor(id: project.id, to: color)
            uiState.project?.colorKey = color
        } catch {
            Log.print.error("[ProjectServices] Color change failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
            uiState.color = project.colorKey
        }
    }

    func removeLink(_ info: ProjectLinkInfo) async {
        do {
            try await store.removeLink(id: info.link.id, from: uiState.projectId)
            uiState.project?.links.removeAll { $0.id == info.link.id }
            uiState.sections = ProjectServicesUiState.sections(
                from: uiState.sections.flatMap(\.links).filter { $0.id != info.id }
            )
            uiState.toastMessage = ToastMessage(String(localized: "Removed from the project", comment: "Project services: toast after a link was removed."))
        } catch {
            Log.print.error("[ProjectServices] Remove link failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
        }
    }

    func deleteProject() async {
        do {
            uiState.isDeleted = true
            try await store.delete(id: uiState.projectId)
        } catch {
            uiState.isDeleted = false
            Log.print.error("[ProjectServices] Delete failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
        }
    }
}
