import SwiftUI

/// After Add on a widget that pins a target (plan `now-tab.md` §4): the
/// Firebase projects (or projects) the user has, one row each. A target a
/// widget of the kind already pins shows "On Now" and can't be picked again
/// (one widget per target). Shared by every target-pinning kind. In remove
/// mode (Remove on a kind with several widgets) it lists the widgets' targets
/// and the pick is the one to remove.
struct NowWidgetTargetPicker: View {

    let request: NowWidgetTargetRequest
    let onPick: (NowWidgetTargetRequest.Choice) -> Void

    private var isRemoving: Bool { request.purpose == .remove }
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if request.choices.isEmpty {
                    StackEmptyStateView(
                        systemImage: NowWidgetCopy.systemImage(request.kind),
                        title: NowWidgetTargetPickerCopy.emptyTitle,
                        message: NowWidgetTargetPickerCopy.emptyMessage(request.kind),
                        actionTitle: NowWidgetTargetPickerCopy.close,
                        identifier: "now.targetPicker.empty",
                        buttonIdentifier: "now.targetPicker.empty.close",
                        action: onCancel
                    )
                } else {
                    List {
                        Section {
                            ForEach(request.choices) { choice in
                                buildRow(choice)
                            }
                        } footer: {
                            Text(isRemoving ? NowWidgetTargetPickerCopy.removeFooter : NowWidgetTargetPickerCopy.footer)
                        }
                    }
                }
            }
            .navigationTitle(isRemoving ? NowWidgetTargetPickerCopy.removeTitle : NowWidgetTargetPickerCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NowWidgetTargetPickerCopy.cancel, action: onCancel)
                        .accessibilityIdentifier("now.targetPicker.cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("now.targetPicker.\(request.kind.analyticsValue)")
    }

    private func buildRow(_ choice: NowWidgetTargetRequest.Choice) -> some View {
        Button {
            onPick(choice)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.option.name)
                        .foregroundStyle(.primary)
                    if let detail = choice.option.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if choice.isOnNow, !isRemoving {
                    Text(NowWidgetTargetPickerCopy.onNow)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(choice.isOnNow && !isRemoving)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("now.targetPicker.choice")
    }
}

// MARK: - Copy

enum NowWidgetTargetPickerCopy {

    static var title: String {
        String(localized: "now.targetPicker.title", defaultValue: "Choose a Project",
               comment: "Now: title of the sheet that asks which Firebase project a new widget shows, after Add in the Widgets gallery.")
    }

    static var footer: String {
        String(localized: "now.targetPicker.footer", defaultValue: "The widget shows this project. Add the widget again to follow another one.",
               comment: "Now: help under the list of projects a new widget can show.")
    }

    static var removeTitle: String {
        String(localized: "now.targetPicker.remove.title", defaultValue: "Remove Which Widget?",
               comment: "Now: title of the sheet that asks which of several widgets of the same kind (one per project) to remove, after Remove in the Widgets gallery.")
    }

    static var removeFooter: String {
        String(localized: "now.targetPicker.remove.footer", defaultValue: "The widget that shows this project leaves Now.",
               comment: "Now: help under the list of projects when picking which widget to remove. \"Now\" is the product name of the tab, never translated.")
    }

    static var onNow: String {
        String(localized: "now.targetPicker.onNow", defaultValue: "On Now",
               comment: "Now: a project that a widget of this kind already shows (it can't be picked twice). \"Now\" is the product name of the tab, never translated.")
    }

    static var cancel: String {
        String(localized: "now.targetPicker.cancel", defaultValue: "Cancel",
               comment: "Now: button that closes the project picker without adding the widget.")
    }

    static var close: String {
        String(localized: "now.targetPicker.close", defaultValue: "Close",
               comment: "Now: button of the project picker when there is no project to pick.")
    }

    static var emptyTitle: String {
        String(localized: "now.targetPicker.empty.title", defaultValue: "No Projects Yet",
               comment: "Now: title of the project picker when the user's accounts have no project to show.")
    }

    static func emptyMessage(_ kind: NowWidgetKind) -> String {
        if kind == .projectSpotlight {
            return String(localized: "now.targetPicker.empty.projects",
                          defaultValue: "Your projects show here once you create one.",
                          comment: "Now: message of the project picker of Project Spotlight when the user has no project yet.")
        }
        return String(localized: "now.targetPicker.empty.message",
                      defaultValue: "Your Firebase projects show here once your accounts have synced.",
                      comment: "Now: message of the project picker when no Firebase project is known yet.")
    }
}
