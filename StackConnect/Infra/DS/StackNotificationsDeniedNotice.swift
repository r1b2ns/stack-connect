import SwiftUI

/// Notifications are off for StackConnect in iOS Settings: a note, then an
/// "Open Settings" button. Two List rows, meant to sit inside a `Section`
/// (Settings › Push and its sub-screens).
struct StackNotificationsDeniedNotice: View {

    var text: String = String(localized: "Notifications are off for StackConnect. Turn them on in Settings to get these alerts.",
                              comment: "Settings › Push › Notifications: notifications are denied for the app in iOS Settings.")
    var noteIdentifier = "notificationsDenied.note"
    var buttonIdentifier = "notificationsDenied.openSettings"
    let onOpenSettings: () -> Void

    var body: some View {
        StackNoteBox(text: text)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .accessibilityIdentifier(noteIdentifier)
        Button(String(localized: "Open Settings", comment: "Opens the app's page in the Settings app."), action: onOpenSettings)
            .accessibilityIdentifier(buttonIdentifier)
    }
}

#Preview {
    List {
        Section {
            StackNotificationsDeniedNotice(onOpenSettings: {})
        }
    }
}
