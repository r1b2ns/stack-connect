import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol StackProjectItemPickerViewModelProtocol: ObservableObject {
    var uiState: StackProjectItemPickerUiState { get set }
    func load() async
    /// Selects or deselects `item`; the editor hears it right away.
    func toggle(_ item: StackProjectItem)
    /// A Firebase section whose live load failed: try again.
    func retry(accountId: String) async
    func clearSearch()
}

// MARK: - UiState

struct StackProjectItemPickerUiState {
    /// One section per account (App Store Connect, Google Play, Firebase,
    /// then the code hosts), every account included.
    var sections: [StackProjectCandidateSection] = []
    /// The selected items, in the order they were picked.
    var selection: [StackProjectItem] = []
    var query = ""
    var hasLoaded = false

    func isSelected(_ item: StackProjectItem) -> Bool {
        selection.contains(item)
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The sections narrowed to the search (an item's name or identifier,
    /// or its account's name or store); sections left empty are dropped
    /// while searching.
    var visibleSections: [StackProjectCandidateSection] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return sections }
        return sections.compactMap { section in
            let accountMatches = Self.matches(section.account.name, needle) || Self.matches(section.provider.displayName, needle)
            let candidates = accountMatches ? section.candidates : section.candidates.filter {
                Self.matches($0.title, needle) || Self.matches($0.detail ?? "", needle)
            }
            guard !candidates.isEmpty else { return nil }
            var narrowed = section
            narrowed.candidates = candidates
            return narrowed
        }
    }

    /// No account at all: nothing to link.
    var showsNoAccounts: Bool { hasLoaded && sections.isEmpty }

    var showsNoResults: Bool { isSearching && !sections.isEmpty && visibleSections.isEmpty }

    private static func matches(_ text: String, _ needle: String) -> Bool {
        text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

// MARK: - Implementation

/// "Link Items": every linkable item of every stored account, from the
/// accounts' caches (`StackProjectInventoryLoading`). A Firebase account with
/// nothing cached (its project list was never opened) loads its projects
/// live through the Firebase project list's own service.
@MainActor
final class StackProjectItemPickerViewModel: StackProjectItemPickerViewModelProtocol {

    @Published var uiState: StackProjectItemPickerUiState

    private let inventoryLoader: StackProjectInventoryLoading
    private let firebaseLoader: StackProjectFirebaseLoading
    private let onChange: ([StackProjectItem]) -> Void

    init(
        selection: [StackProjectItem],
        inventory: StackProjectInventoryLoading,
        firebaseLoader: StackProjectFirebaseLoading,
        onChange: @escaping ([StackProjectItem]) -> Void
    ) {
        self.uiState = StackProjectItemPickerUiState(selection: selection)
        self.inventoryLoader = inventory
        self.firebaseLoader = firebaseLoader
        self.onChange = onChange
    }

    func load() async {
        let inventory = await inventoryLoader.load()
        uiState.sections = inventory.candidateSections()
        uiState.hasLoaded = true
        for section in uiState.sections where section.provider == .firebase && section.candidates.isEmpty {
            await loadFirebase(section.account)
        }
    }

    func toggle(_ item: StackProjectItem) {
        if let index = uiState.selection.firstIndex(of: item) {
            uiState.selection.remove(at: index)
        } else {
            uiState.selection.append(item)
        }
        onChange(uiState.selection)
    }

    func retry(accountId: String) async {
        guard let section = uiState.sections.first(where: { $0.account.id == accountId }) else { return }
        await loadFirebase(section.account)
    }

    func clearSearch() {
        uiState.query = ""
    }

    private func loadFirebase(_ account: AccountModel) async {
        update(accountId: account.id) { $0.state = .loading }
        do {
            let projects = try await firebaseLoader.projects(of: account)
            var inventory = StackProjectInventory()
            inventory.setFirebaseProjects(projects, accountId: account.id)
            let candidates = inventory.candidates(of: account)
            update(accountId: account.id) {
                $0.candidates = candidates
                $0.state = .loaded
            }
        } catch {
            Log.print.error("[Projects] Failed to load Firebase projects for the picker: \(error.localizedDescription, privacy: .public)")
            let message = error.userFacingMessage
            update(accountId: account.id) { $0.state = .failed(message) }
        }
    }

    private func update(accountId: String, _ change: (inout StackProjectCandidateSection) -> Void) {
        guard let index = uiState.sections.firstIndex(where: { $0.account.id == accountId }) else { return }
        change(&uiState.sections[index])
    }
}
