import Foundation
import StackProtocols

// MARK: - Draft

/// A project's color and icon while the editor is open. A photo picked in
/// this editor session is only *staged* (`stagedPhoto`, a temporary file):
/// it becomes the project's `.photo` file on Save, and is dropped on Cancel.
struct StackProjectIconDraft: Hashable {
    var appearance: StackProjectAppearance
    /// A new photo not saved yet: wins over `appearance.icon`.
    var stagedPhoto: URL?

    init(appearance: StackProjectAppearance = StackProjectAppearance(), stagedPhoto: URL? = nil) {
        self.appearance = appearance
        self.stagedPhoto = stagedPhoto
    }

    /// The sheet's tab of the current icon (the symbol tab for the default look).
    var kind: StackProjectIcon.Kind {
        stagedPhoto != nil ? .photo : appearance.icon?.kind ?? .symbol
    }

    /// The swatch shown selected: the default tint is orange.
    var pickerColor: StackProjectColor {
        appearance.color ?? .orange
    }

    /// The analytics value of the picked source.
    var analyticsValue: String {
        if stagedPhoto != nil { return "photo" }
        return appearance.icon?.analyticsValue ?? "default"
    }

    var hasPhoto: Bool {
        if stagedPhoto != nil { return true }
        if case .photo = appearance.icon { return true }
        return false
    }
}

// MARK: - App option

/// An app of the project whose store icon can be the project's.
struct StackProjectIconAppOption: Identifiable, Hashable {
    let item: StackProjectItem
    let title: String
    /// The app's account, under the title.
    let subtitle: String
    let iconURL: URL

    var id: StackProjectItem { item }

    /// The project's apps (App Store and Google Play items) that resolve with
    /// a known icon, in link order.
    static func options(for items: [StackProjectItem], inventory: StackProjectInventory) -> [StackProjectIconAppOption] {
        items.filter(StackProjectIcon.canLendIcon).compactMap { item in
            guard let resolved = inventory.resolve(item), let iconURL = resolved.iconURL else { return nil }
            return StackProjectIconAppOption(item: item, title: resolved.title, subtitle: resolved.account.name, iconURL: iconURL)
        }
    }
}

// MARK: - Protocol

@MainActor
protocol StackProjectIconPickerViewModelProtocol: ObservableObject {
    var uiState: StackProjectIconPickerUiState { get }
    func selectTab(_ tab: StackProjectIcon.Kind)
    func selectColor(_ color: StackProjectColor)
    func selectInitials()
    func selectSymbol(_ name: String)
    func selectApp(_ item: StackProjectItem)
    /// A photo from the library or the camera: cropped, downscaled, staged.
    func usePhoto(_ data: Data) async
    /// "Choose from Library" / "Take Photo" taps (the library picker isn't a
    /// plain button).
    func trackPhotoSource(_ button: AnalyticsButton)
    /// OK: hands the draft to the editor.
    func confirm()
    /// Cancel: the editor's draft stays as it was.
    func cancel()
}

// MARK: - UiState

struct StackProjectIconPickerUiState {
    var tab: StackProjectIcon.Kind
    var draft: StackProjectIconDraft
    var tile: StackProjectTile
    /// Only the apps with a known icon.
    let apps: [StackProjectIconAppOption]
    let isCameraAvailable: Bool
    /// The initials option's preview: the project's initials ("A" while the
    /// name has none).
    var initials: String = "A"
    var isProcessingPhoto = false
    var errorMessage: String?

    var symbols: [String] { StackProjectIcon.symbols }
    /// The Symbol tab's labeled groups; the first also holds the initials.
    var symbolSections: [StackProjectIcon.SymbolSection] { StackProjectIcon.SymbolSection.allCases }
    var colors: [StackProjectColor] { StackProjectColor.allCases }

    var isInitialsSelected: Bool {
        draft.stagedPhoto == nil && draft.appearance.icon == .initials
    }

    /// The default look selects the default symbol.
    func isSymbolSelected(_ name: String) -> Bool {
        guard draft.stagedPhoto == nil else { return false }
        switch draft.appearance.icon {
        case .symbol(let selected): return selected == name
        case nil:                   return name == StackProjectIcon.defaultSymbol
        default:                    return false
        }
    }

    func isAppSelected(_ item: StackProjectItem) -> Bool {
        draft.stagedPhoto == nil && draft.appearance.icon == .app(item)
    }
}

// MARK: - Implementation

@MainActor
final class StackProjectIconPickerViewModel: StackProjectIconPickerViewModelProtocol {

    @Published private(set) var uiState: StackProjectIconPickerUiState

    private let name: String
    private let items: [StackProjectItem]
    private let files: StackProjectIconFileStoring
    private let processor: StackProjectPhotoProcessing
    private let analytics: AnalyticsTracking
    private let onConfirm: (StackProjectIconDraft) -> Void
    /// The draft the sheet opened with: its staged photo belongs to the editor.
    private let initialDraft: StackProjectIconDraft
    /// Photos staged by this sheet: the ones not handed to the editor are
    /// deleted when it closes.
    private var stagedHere: [URL] = []
    private var isClosed = false

    init(
        name: String,
        items: [StackProjectItem],
        draft: StackProjectIconDraft,
        apps: [StackProjectIconAppOption],
        isCameraAvailable: Bool,
        files: StackProjectIconFileStoring = StackProjectIconFileStore.shared,
        processor: StackProjectPhotoProcessing = StackProjectPhotoProcessor(),
        analytics: AnalyticsTracking = AnalyticsService.shared,
        onConfirm: @escaping (StackProjectIconDraft) -> Void
    ) {
        self.name = name
        self.items = items
        self.files = files
        self.processor = processor
        self.analytics = analytics
        self.onConfirm = onConfirm
        self.initialDraft = draft
        uiState = StackProjectIconPickerUiState(
            tab: draft.kind, draft: draft, tile: .default, apps: apps, isCameraAvailable: isCameraAvailable
        )
        uiState.initials = StackProjectIcon.initials(of: name) ?? "A"
        uiState.tile = tile(for: draft)
    }

    func selectTab(_ tab: StackProjectIcon.Kind) {
        guard tab != uiState.tab else { return }
        uiState.tab = tab
        uiState.errorMessage = nil
        analytics.track(.buttonTap(.projectIconTab, on: .projectIconPicker,
                                   parameters: [AnalyticsParameterKey.tab: .string(tab.rawValue)]))
    }

    func selectColor(_ color: StackProjectColor) {
        var draft = uiState.draft
        draft.appearance.color = color
        update(draft)
    }

    func selectInitials() {
        setIcon(.initials)
    }

    func selectSymbol(_ name: String) {
        guard StackProjectIcon.symbols.contains(name) else { return }
        setIcon(.symbol(name))
    }

    func selectApp(_ item: StackProjectItem) {
        guard uiState.apps.contains(where: { $0.item == item }) else { return }
        setIcon(.app(item))
    }

    func usePhoto(_ data: Data) async {
        uiState.isProcessingPhoto = true
        uiState.errorMessage = nil
        defer { uiState.isProcessingPhoto = false }
        let processor = processor
        let files = files
        do {
            let url = try await Task.detached(priority: .userInitiated) {
                try files.stage(try processor.squareJPEG(from: data))
            }.value
            guard !isClosed else {
                files.discard(staged: url)
                return
            }
            stagedHere.append(url)
            var draft = uiState.draft
            draft.stagedPhoto = url
            update(draft)
        } catch {
            Log.print.error("[Projects] Failed to use a photo as a project icon: \(error.localizedDescription, privacy: .public)")
            uiState.errorMessage = StackProjectIconCopy.photoError
        }
    }

    func trackPhotoSource(_ button: AnalyticsButton) {
        analytics.track(.buttonTap(button, on: .projectIconPicker))
    }

    func confirm() {
        guard !isClosed else { return }
        isClosed = true
        let draft = uiState.draft
        discardStaged(except: draft.stagedPhoto)
        analytics.track(.action(.setProjectIcon, on: .projectIconPicker,
                                parameters: [AnalyticsParameterKey.kind: .string(draft.analyticsValue)]))
        onConfirm(draft)
    }

    func cancel() {
        guard !isClosed else { return }
        isClosed = true
        discardStaged(except: initialDraft.stagedPhoto)
    }

    // MARK: - Helpers

    private func setIcon(_ icon: StackProjectIcon) {
        var draft = uiState.draft
        draft.appearance.icon = icon
        draft.stagedPhoto = nil
        update(draft)
    }

    private func update(_ draft: StackProjectIconDraft) {
        uiState.draft = draft
        uiState.errorMessage = nil
        uiState.tile = tile(for: draft)
    }

    private func tile(for draft: StackProjectIconDraft) -> StackProjectTile {
        let apps = uiState.apps
        return StackProjectTile(
            name: name, appearance: draft.appearance, items: items, stagedPhoto: draft.stagedPhoto,
            photoURL: files.url(for:),
            app: { item in apps.first { $0.item == item }.map { ($0.iconURL, $0.title) } }
        )
    }

    private func discardStaged(except kept: URL?) {
        for url in stagedHere where url != kept {
            files.discard(staged: url)
        }
        stagedHere.removeAll()
    }
}
