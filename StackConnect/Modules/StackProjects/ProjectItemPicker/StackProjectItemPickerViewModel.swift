import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol StackProjectItemPickerViewModelProtocol: ObservableObject {
    var uiState: StackProjectItemPickerUiState { get set }
    func load() async
    /// Selects or deselects `item`. Nothing is applied before `done()`.
    func toggle(_ item: StackProjectItem)
    /// Done: hands the selection to the caller (the editor's draft, or the
    /// project itself), which then closes the picker.
    func done()
    /// Back / Cancel. Returns `true` when the picker can close right away
    /// (no change to lose); otherwise asks first (`isConfirmingDiscard`).
    func requestLeave() -> Bool
    /// "Discard" in the alert: restores the initial selection. The picker
    /// then closes.
    func discardChanges()
    /// "Keep Editing" in the alert.
    func keepEditing()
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
    /// The selection the picker opened with: what Back restores.
    let initialSelection: [StackProjectItem]
    var query = ""
    var hasLoaded = false
    /// The "Discard Changes?" alert is on screen.
    var isConfirmingDiscard = false

    init(selection: [StackProjectItem]) {
        self.selection = selection
        self.initialSelection = selection
    }

    /// The user selected or deselected something since the picker opened
    /// (selecting then deselecting the same item is no change).
    var hasChanges: Bool { Set(selection) != Set(initialSelection) }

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
    private let analytics: AnalyticsTracking
    private let onDone: ([StackProjectItem]) -> Void

    /// `onDone` gets the selection when the user taps Done, and only then.
    init(
        selection: [StackProjectItem],
        inventory: StackProjectInventoryLoading,
        firebaseLoader: StackProjectFirebaseLoading,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        onDone: @escaping ([StackProjectItem]) -> Void
    ) {
        self.uiState = StackProjectItemPickerUiState(selection: selection)
        self.inventoryLoader = inventory
        self.firebaseLoader = firebaseLoader
        self.analytics = analytics
        self.onDone = onDone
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
    }

    func done() {
        analytics.track(.buttonTap(.done, on: .projectItemPicker))
        onDone(uiState.selection)
    }

    func requestLeave() -> Bool {
        analytics.track(.buttonTap(.back, on: .projectItemPicker))
        guard uiState.hasChanges else { return true }
        uiState.isConfirmingDiscard = true
        return false
    }

    func discardChanges() {
        analytics.track(.buttonTap(.discard, on: .projectItemPicker))
        uiState.isConfirmingDiscard = false
        uiState.selection = uiState.initialSelection
    }

    func keepEditing() {
        analytics.track(.buttonTap(.keepEditing, on: .projectItemPicker))
        uiState.isConfirmingDiscard = false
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
