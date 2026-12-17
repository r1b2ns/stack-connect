import PhotosUI
import SwiftUI

// MARK: - Factory

@MainActor
struct StackProjectIconPickerViewFactory {
    /// The project editor's "Project Icon" sheet. The editor makes the view
    /// model (its OK hands the icon to the editor's draft). `onClose` closes
    /// the sheet (OK and Cancel).
    static func build(makeViewModel: @escaping () -> StackProjectIconPickerViewModel, onClose: @escaping () -> Void) -> some View {
        StackProjectIconPickerEntry(makeViewModel: makeViewModel, onClose: onClose)
    }
}

// MARK: - Entry

private struct StackProjectIconPickerEntry: View {
    @StateObject private var coordinator = StackProjectIconPickerCoordinator()
    @StateObject private var viewModel: StackProjectIconPickerViewModel
    let onClose: () -> Void

    init(makeViewModel: @escaping () -> StackProjectIconPickerViewModel, onClose: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            StackProjectIconPickerView(viewModel: viewModel, onClose: onClose)
        }
        .environmentObject(coordinator)
        .stackFormSheet()
    }
}

// MARK: - View

/// An 80 pt live preview, then Symbol | Photo | Apps: a color with the
/// initials or a symbol, a square photo (library or camera), or the store
/// icon of one of the project's apps. OK applies to the editor's draft;
/// Cancel (or a swipe down) drops the changes.
struct StackProjectIconPickerView<ViewModel: StackProjectIconPickerViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onClose: () -> Void
    @EnvironmentObject private var coordinator: StackProjectIconPickerCoordinator
    @State private var pickedPhoto: PhotosPickerItem?

    private var state: StackProjectIconPickerUiState { viewModel.uiState }

    var body: some View {
        Form {
            buildHeader()
            switch state.tab {
            case .symbol: buildSymbolTab()
            case .photo:  buildPhotoTab()
            case .app:    buildAppsTab()
            }
        }
        .navigationTitle(StackProjectIconCopy.sheetTitle)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.projectIconPicker)
        .toolbar { buildToolbar() }
        .interactiveDismissDisabled(state.isProcessingPhoto)
        // A swipe down is a Cancel (OK already closed the draft: no-op).
        .onDisappear { viewModel.cancel() }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await viewModel.usePhoto(data)
                } else {
                    // Unreadable: the view model reports it.
                    await viewModel.usePhoto(Data())
                }
                pickedPhoto = nil
            }
        }
        .fullScreenCover(isPresented: $coordinator.isShowingCamera) {
            StackCameraPicker { data in
                coordinator.dismissCamera()
                guard let data else { return }
                Task { await viewModel.usePhoto(data) }
            }
            .ignoresSafeArea()
        }
    }

    // MARK: - Header

    private func buildHeader() -> some View {
        Section {
            VStack(spacing: 16) {
                StackProjectIconView(tile: state.tile, size: 80)
                    .overlay {
                        if state.isProcessingPhoto {
                            ProgressView()
                                .controlSize(.large)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(StackProjectIconCopy.sheetTitle)
                    .accessibilityValue(state.tile.accessibilityDescription)
                    .accessibilityIdentifier("projectIcon.preview")

                Picker(StackProjectIconCopy.sheetTitle, selection: Binding(get: { state.tab }, set: { viewModel.selectTab($0) })) {
                    ForEach(StackProjectIcon.Kind.allCases) { kind in
                        Text(StackProjectIconCopy.title(of: kind)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("projectIcon.tabs")
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        }
    }

    // MARK: - Symbol

    @ViewBuilder
    private func buildSymbolTab() -> some View {
        Section(StackProjectIconCopy.color) {
            StackColorSwatchPicker(
                items: state.colors,
                selection: Binding(get: { state.draft.pickerColor }, set: { viewModel.selectColor($0) }),
                color: \.color,
                name: \.name
            )
            .padding(.vertical, 4)
            .accessibilityIdentifier("projectIcon.colors")
        }
        ForEach(Array(state.symbolSections.enumerated()), id: \.element) { index, section in
            buildSymbolSection(section, includesInitials: index == 0)
        }
    }

    /// One labeled group of 44 pt+ cells; the first group starts with the
    /// initials option.
    private func buildSymbolSection(_ section: StackProjectIcon.SymbolSection, includesInitials: Bool) -> some View {
        Section(StackProjectIconCopy.title(of: section)) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 64), spacing: 8)], spacing: 8) {
                if includesInitials {
                    buildGlyphCell(
                        tile: StackProjectTile(content: .initials(state.initials),
                                               color: state.draft.appearance.color),
                        name: StackProjectIconCopy.initials,
                        isSelected: state.isInitialsSelected,
                        identifier: "projectIcon.initials"
                    ) {
                        viewModel.selectInitials()
                    }
                }
                ForEach(section.symbols, id: \.self) { symbol in
                    buildGlyphCell(
                        tile: StackProjectTile(content: .symbol(symbol), color: state.draft.appearance.color),
                        name: StackProjectIconCopy.symbolName(symbol),
                        isSelected: state.isSymbolSelected(symbol),
                        identifier: "projectIcon.symbol.\(symbol)"
                    ) {
                        viewModel.selectSymbol(symbol)
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func buildGlyphCell(tile: StackProjectTile, name: String, isSelected: Bool, identifier: String,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            StackProjectIconView(tile: tile, size: 40)
                .padding(4)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0)
                }
                .frame(minWidth: 52, minHeight: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(name)
        .accessibilityValue(isSelected ? StackProjectIconCopy.selected : "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Photo

    private func buildPhotoTab() -> some View {
        Section {
            PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
                Label(StackProjectIconCopy.chooseFromLibrary, systemImage: "photo.on.rectangle")
                    .frame(minHeight: 44)
            }
            .simultaneousGesture(TapGesture().onEnded { viewModel.trackPhotoSource(.choosePhoto) })
            .disabled(state.isProcessingPhoto)
            .accessibilityIdentifier("projectIcon.photo.library")

            if state.isCameraAvailable {
                Button {
                    viewModel.trackPhotoSource(.takePhoto)
                    coordinator.showCamera()
                } label: {
                    Label(StackProjectIconCopy.takePhoto, systemImage: "camera")
                        .frame(minHeight: 44)
                }
                .disabled(state.isProcessingPhoto)
                .accessibilityIdentifier("projectIcon.photo.camera")
            }

            if let error = state.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } footer: {
            Text(StackProjectIconCopy.photoFooter)
        }
    }

    // MARK: - Apps

    @ViewBuilder
    private func buildAppsTab() -> some View {
        if state.apps.isEmpty {
            Section {
                ContentUnavailableView(
                    StackProjectIconCopy.noAppsTitle,
                    systemImage: "app.dashed",
                    description: Text(StackProjectIconCopy.noAppsMessage)
                )
                .listRowBackground(Color.clear)
            } footer: {
                Text(StackProjectIconCopy.appsFooter)
            }
        } else {
            Section {
                ForEach(state.apps) { app in
                    buildAppRow(app)
                }
            } footer: {
                Text(StackProjectIconCopy.appsFooter)
            }
        }
    }

    private func buildAppRow(_ app: StackProjectIconAppOption) -> some View {
        let isSelected = state.isAppSelected(app.item)
        return Button {
            viewModel.selectApp(app.item)
        } label: {
            HStack(spacing: 12) {
                StackProjectIconView(tile: StackProjectTile(content: .app(iconURL: app.iconURL, title: app.title), color: nil), size: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(app.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isSelected ? StackProjectIconCopy.selected : "")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("projectIcon.app.\(app.title)")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .projectIconPicker) {
                viewModel.cancel()
                onClose()
            }
            .accessibilityIdentifier("projectIcon.cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(String(localized: "OK")) {
                viewModel.confirm()
                onClose()
            }
            .fontWeight(.semibold)
            .disabled(state.isProcessingPhoto)
            .accessibilityIdentifier("projectIcon.ok")
        }
    }
}
