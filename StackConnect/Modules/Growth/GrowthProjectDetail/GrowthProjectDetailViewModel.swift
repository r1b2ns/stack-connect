import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol GrowthProjectDetailViewModelProtocol: ObservableObject {
    var uiState: GrowthProjectDetailUiState { get set }
    /// The cached project (apps) and the user's menu order.
    func load() async
    func moveSection(from source: IndexSet, to destination: Int) async
    func toggleFavorite() async
}

// MARK: - UiState

struct GrowthProjectDetailUiState {
    var project: GrowthProject
    var account: AccountModel
    /// Built from the service's capabilities, in the user's order.
    var sections: [GrowthMenuSection]
    var isFavorite = false

    init(project: GrowthProject, account: AccountModel) {
        self.project = project
        self.account = account
        self.sections = GrowthMenuSection.sections(for: project.descriptor.capabilities)
    }

    /// The menu row's second line: the app count for Apps.
    func subtitle(for section: GrowthMenuSection) -> String? {
        guard section == .apps, !project.apps.isEmpty else { return nil }
        return String(localized: "\(project.apps.count) apps", comment: "Growth project menu: number of apps under the Apps row.")
    }
}

// MARK: - Implementation

@MainActor
final class GrowthProjectDetailViewModel: GrowthProjectDetailViewModelProtocol {

    @Published var uiState: GrowthProjectDetailUiState

    private let repository: GrowthRepository
    private let storage: PersistentStorable
    private let analytics: AnalyticsTracking

    init(
        project: GrowthProject,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.uiState = GrowthProjectDetailUiState(project: project, account: account)
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.repository = GrowthRepository(storage: storage)
        self.analytics = analytics
    }

    func load() async {
        do {
            let projects = try await repository.projects(accountId: uiState.account.id)
            if let cached = projects.first(where: { $0.id == uiState.project.id }) {
                uiState.project = cached
            }
            var annotation = try await repository.annotation(for: uiState.project)
            if annotation?.menuOrder == nil, let legacyOrder = await legacyMenuOrder() {
                // First open with the flag ON: carry the order the Firebase
                // screen saved, once.
                annotation = try await repository.annotate(uiState.project) { $0.menuOrder = legacyOrder }
                Log.print.info("[GrowthProjectDetail] Menu order carried over from the Firebase screen")
            }
            uiState.isFavorite = annotation?.isFavorite ?? false
            let available = GrowthMenuSection.sections(for: uiState.project.descriptor.capabilities)
            uiState.sections = GrowthMenuSection.ordered(available, by: annotation?.menuOrder)
        } catch {
            Log.print.error("[GrowthProjectDetail] Load failed: \(error.localizedDescription)")
        }
    }

    /// The menu order the Firebase project screen (flag OFF) saved
    /// (`firebase-menu-order.<projectId>`), in `GrowthMenuSection` raw values;
    /// `nil` when it saved none.
    private func legacyMenuOrder() async -> [String]? {
        guard uiState.project.origin.provider == .firebase,
              let saved = try? await storage.fetch(FirebaseProjectMenuOrder.self, id: "firebase-menu-order.\(uiState.project.origin.externalId)")
        else { return nil }
        let order = GrowthMenuSection.sections(fromFirebaseMenuItems: saved.orderedItems).map(\.rawValue)
        return order.isEmpty ? nil : order
    }

    func moveSection(from source: IndexSet, to destination: Int) async {
        uiState.sections.move(fromOffsets: source, toOffset: destination)
        let order = uiState.sections.map(\.rawValue)
        do {
            try await repository.annotate(uiState.project) { $0.menuOrder = order }
            Log.print.info("[GrowthProjectDetail] Saved menu order")
            analytics.track(.action(.reorderServices, on: .growthProjectDetail, result: .success))
        } catch {
            analytics.track(.action(.reorderServices, on: .growthProjectDetail, result: .failure))
            Log.print.error("[GrowthProjectDetail] Failed to save menu order: \(error.localizedDescription)")
        }
    }

    func toggleFavorite() async {
        let enabled = !uiState.isFavorite
        do {
            try await repository.annotate(uiState.project) { $0.isFavorite = enabled }
            uiState.isFavorite = enabled
            analytics.track(.action(.toggleFavorite, on: .growthProjectDetail, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]))
        } catch {
            analytics.track(.action(.toggleFavorite, on: .growthProjectDetail, result: .failure, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]))
            Log.print.error("[GrowthProjectDetail] Favorite failed: \(error.localizedDescription)")
        }
    }
}
