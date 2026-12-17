import SwiftUI

// MARK: - Factory

@MainActor
struct NowWidgetsViewFactory {
    /// The Widgets gallery of Now (task C3 fills it).
    static func build(request: NowWidgetsRequest, onClose: @escaping () -> Void) -> some View {
        NavigationStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
                .navigationTitle(NowWidgetsCopy.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(NowEditCopy.done, action: onClose)
                    }
                }
        }
    }
}

// MARK: - Copy

enum NowWidgetsCopy {

    static var title: String {
        String(localized: "now.widgets.title", defaultValue: "Widgets",
               comment: "Now: title of the gallery of widgets that can be added to or removed from Now.")
    }
}
