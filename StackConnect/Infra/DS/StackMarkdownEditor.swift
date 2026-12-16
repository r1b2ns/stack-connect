import SwiftUI

/// A Markdown body in a Form row: a monospaced `TextEditor` with a
/// placeholder while writing, or the text rendered (`StackMarkdownText`)
/// while previewing. The Write / Preview switch stays with the caller (its
/// own toolbar). Used by New Issue and the New Release notes.
struct StackMarkdownEditor<FocusValue: Hashable>: View {

    @Binding var text: String
    let isPreview: Bool
    let placeholder: String
    /// Shown in preview when `text` is blank.
    let emptyPreview: String
    var minHeight: CGFloat = 180
    /// `<identifier>` for the editor, `<identifier>Preview`… kept as the
    /// callers' own ids.
    let editorIdentifier: String
    let previewIdentifier: String
    /// The caller's focus state and the value that means this editor.
    var focus: FocusState<FocusValue?>.Binding?
    var focusValue: FocusValue?

    var body: some View {
        if isPreview {
            Group {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(emptyPreview)
                        .foregroundStyle(.secondary)
                } else {
                    StackMarkdownText(markdown: text, font: .body)
                }
            }
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(previewIdentifier)
        } else {
            editor
                .font(.callout.monospaced())
                .frame(minHeight: minHeight)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(.callout.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(placeholder)
                .accessibilityIdentifier(editorIdentifier)
        }
    }

    @ViewBuilder
    private var editor: some View {
        if let focus, let focusValue {
            TextEditor(text: $text).focused(focus, equals: focusValue)
        } else {
            TextEditor(text: $text)
        }
    }
}

#Preview {
    Form {
        StackMarkdownEditor<Int>(text: .constant("## What's Changed\n* Fix a crash"), isPreview: true, placeholder: "Notes",
                                 emptyPreview: "Nothing yet", editorIdentifier: "editor", previewIdentifier: "preview",
                                 focus: nil, focusValue: nil)
    }
}
