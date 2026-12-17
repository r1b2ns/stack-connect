import SwiftUI
import UIKit
import UniformTypeIdentifiers
import StackProtocols

// MARK: - Key File Input

/// Reusable credential-file input for `Form`s:
/// `{caption} ——— {paste}` over a monospaced editor, followed by an
/// "Import …" button backed by `.fileImporter`.
///
/// Used by Add Account for the App Store Connect `.p8` key and the Firebase /
/// Google Play service-account JSON keys. Drop it inside a `Section`; the
/// section's header/footer stay with the caller.
///
/// ```swift
/// Section {
///     StackKeyFileInput(
///         title: String(localized: "Service Account Key (JSON)"),
///         text: $json,
///         importTitle: String(localized: "Import .json file"),
///         allowedContentTypes: [.json]
///     )
/// } footer: { … }
/// ```
///
/// The imported file is read as UTF-8 into `text`. Its content is never logged —
/// these files hold private keys.
///
/// Pass `trackingScreen` to send `button_tap` events (`.paste` / `.importFile`)
/// for the paste and import buttons on that screen. Only the tap is tracked,
/// never the key content.
struct StackKeyFileInput: View {

    let title: String
    @Binding var text: String
    let importTitle: String
    let allowedContentTypes: [UTType]
    var editorFont: Font = .system(.caption, design: .monospaced)
    var minEditorHeight: CGFloat = 200
    /// The editor never grows past this: a long key (a service account JSON
    /// is ~2,000 characters) scrolls inside the editor instead of stretching
    /// the `Form` row, and with it the whole page, past the screen.
    var maxEditorHeight: CGFloat = 280
    var trackingScreen: AnalyticsScreen?
    /// Called with the imported file's name (`lastPathComponent`) once its
    /// content is in `text`, e.g. to read the Key ID of `AuthKey_<KEYID>.p8`.
    var onFileImported: ((String) -> Void)?
    /// Drives the file picker from outside, e.g. an "Import" button of a
    /// tutorial further down the form. `nil` (the default): the input owns
    /// it. Either way the only `.fileImporter` is this one (SwiftUI presents
    /// a single importer per hierarchy).
    var importerPresentation: Binding<Bool>?

    @State private var ownImporterPresentation = false
    @Environment(\.analytics) private var analytics

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                StackPasteButton(trackingScreen: trackingScreen) { text = $0 }
            }

            TextEditor(text: $text)
                .font(editorFont)
                // Bounded both ways: inside a `Form` the row asks for the
                // editor's ideal height, which is its whole content.
                .frame(minHeight: minEditorHeight, maxHeight: max(minEditorHeight, maxEditorHeight))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            Button {
                if let trackingScreen {
                    analytics.track(.buttonTap(.importFile, on: trackingScreen))
                }
                isImporterPresented.wrappedValue = true
            } label: {
                Label(importTitle, systemImage: "doc.badge.plus")
                    .font(.subheadline)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("stackKeyFileInput.import")
            .fileImporter(
                isPresented: isImporterPresented,
                allowedContentTypes: allowedContentTypes
            ) { result in
                handleImport(result)
            }
        }
    }

    // MARK: - Import

    private var isImporterPresented: Binding<Bool> {
        importerPresentation ?? $ownImporterPresentation
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            Log.print.error("[StackKeyFileInput] File import failed")
            return
        }
        let needsRelease = url.startAccessingSecurityScopedResource()
        defer {
            if needsRelease { url.stopAccessingSecurityScopedResource() }
        }
        do {
            text = try String(contentsOf: url, encoding: .utf8)
            onFileImported?(url.lastPathComponent)
            // Network audit: the event of a file read in, never its content.
            NetworkAuditRecorder.shared?.recordFileImport(
                fileName: url.lastPathComponent,
                byteCount: Int64(text.utf8.count)
            )
        } catch {
            Log.print.error("[StackKeyFileInput] Failed to read imported file: \(error.localizedDescription)")
        }
    }
}

// MARK: - Paste Button

/// Icon-only system `PasteButton` that hands the pasted string to `onPaste`
/// (with a light haptic). Being the system button, iOS pastes without the
/// "Allow Paste" alert, and the button is disabled while the pasteboard holds
/// no text. Its accessibility label ("Paste") comes from the system.
///
/// When `trackingScreen` is set, a `button` (`.paste` by default)
/// `button_tap` is sent on it when a paste actually happens (the system
/// button has no tap hook). The pasted content is never sent nor logged.
struct StackPasteButton: View {

    var trackingScreen: AnalyticsScreen?
    var button: AnalyticsButton = .paste
    let onPaste: (String) -> Void

    @Environment(\.analytics) private var analytics

    var body: some View {
        PasteButton(payloadType: String.self) { strings in
            Self.handlePaste(strings, button: button, on: trackingScreen, analytics: analytics, onPaste: onPaste)
        }
        .labelStyle(.iconOnly)
        // Closest to the former secondary clipboard icon: a small gray
        // circle that reads next to the eye of `StackRevealableSecureField`.
        .buttonBorderShape(.circle)
        .tint(.gray)
        .controlSize(.small)
    }

    /// The paste of `PasteButton`: the first string, reported then handed
    /// over on the main actor (the system may call back off it). Nothing
    /// happens without a string. Shared with `TutorialGuideView`'s `.paste`.
    nonisolated static func handlePaste(
        _ strings: [String],
        button: AnalyticsButton,
        on screen: AnalyticsScreen?,
        analytics: any AnalyticsTracking,
        onPaste: @escaping (String) -> Void
    ) {
        guard let text = firstPastedString(strings) else { return }
        Task { @MainActor in
            if let screen {
                analytics.track(.buttonTap(button, on: screen))
            }
            onPaste(text)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// The string a paste delivers: the first one, `nil` when there is none.
    nonisolated static func firstPastedString(_ strings: [String]) -> String? {
        strings.first
    }
}
