import SwiftUI

/// List section holding one full-width `StackBigButtonStyle` button, usually
/// the screen's primary action at the end of the content (e.g. Remote
/// Config's "Publish", the condition editor's "Create condition").
///
/// The row has no inset and a clear background, so the button reads as a
/// standalone control rather than a cell. The caller owns the button (plain or
/// `StackTrackedButton`), so analytics stay where they already are.
struct StackBigButtonSection<Content: View>: View {

    var kind: StackBigButtonStyle.Kind = .filled
    /// The fill (the plain kind's text) when enabled.
    var tint: Color = .accentColor
    /// Short explanation under the button, or `nil` for none.
    var footer: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        Section {
            content()
                .buttonStyle(StackBigButtonStyle(kind: kind, tint: tint))
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } footer: {
            if let footer {
                Text(footer)
            }
        }
    }
}

/// Label for a `StackBigButtonStyle` button: a white spinner while
/// `isLoading`, otherwise the title (with an optional SF Symbol).
struct StackBigButtonLabel: View {

    let title: String
    var systemImage: String? = nil
    var isLoading = false

    var body: some View {
        if isLoading {
            ProgressView()
                .tint(.white)
        } else if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }
}

#Preview {
    List {
        Section("Content") {
            Text("Row")
        }
        StackBigButtonSection(footer: "Publishes all parameters and conditions to Firebase.") {
            Button {} label: {
                StackBigButtonLabel(title: "Publish", systemImage: "arrow.up.circle.fill")
            }
        }
        StackBigButtonSection {
            Button {} label: {
                StackBigButtonLabel(title: "Publish", isLoading: true)
            }
            .disabled(true)
        }
    }
}
