import SwiftUI

/// "Reorder Groups": the groups in an always-editing list; "Done" hands back
/// their new order, "Cancel" drops it.
struct ProjectsListGroupReorderSheet: View {

    let onDone: ([UUID]) -> Void
    let onCancel: () -> Void

    @State private var groups: [StackProjectGroup]

    init(groups: [StackProjectGroup], onDone: @escaping ([UUID]) -> Void, onCancel: @escaping () -> Void) {
        _groups = State(initialValue: groups)
        self.onDone = onDone
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            buildList()
                .navigationTitle(StackProjectGroupCopy.reorderGroups)
                .navigationBarTitleDisplayMode(.large)
                .toolbar { buildToolbar() }
        }
    }

    private func buildList() -> some View {
        List {
            ForEach(groups) { group in
                Text(group.name)
                    .lineLimit(1)
                    .accessibilityIdentifier("projects.reorderGroups.row")
            }
            .onMove { source, destination in
                groups.move(fromOffsets: source, toOffset: destination)
            }
        }
        .environment(\.editMode, .constant(.active))
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(String(localized: "Cancel"), action: onCancel)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(String(localized: "Done")) {
                onDone(groups.map(\.id))
            }
            .accessibilityIdentifier("projects.reorderGroups.done")
        }
    }
}
