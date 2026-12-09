import SwiftUI

/// "New" in an accent capsule: a Today card that happened after Today was
/// last opened, or an entry that was just added to a screen (TestFlight's
/// All Builds and feedback rows, through `StackListRow(isNew:)`).
struct StackNewBadge: View {
    var body: some View {
        StackCapsuleBadge(title: String(localized: "New"), color: .accentColor)
    }
}
