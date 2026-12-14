import SwiftUI

/// The list of a push settings screen that scrolls, once, to the account it
/// was opened for (Settings › Accounts › an account › Push Notifications).
/// Each account section carries `.id(accountId)`. Without a focused account
/// it is a plain `List`.
struct PushSettingsFocusedList<Content: View>: View {

    private let focusedAccountId: String?
    private let accountIds: [String]
    private let content: Content

    @State private var didFocus = false

    init(focusedAccountId: String?, accountIds: [String], @ViewBuilder content: () -> Content) {
        self.focusedAccountId = focusedAccountId
        self.accountIds = accountIds
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                content
            }
            // The sections arrive after `load()`: scroll once the account's shows.
            .onChange(of: accountIds, initial: true) { _, ids in
                guard let target = PushSettingsAccountFocus.target(focusedAccountId, in: ids, didFocus: didFocus) else { return }
                didFocus = true
                // Next run loop: the new sections are laid out first.
                DispatchQueue.main.async {
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
    }
}

/// When a push settings list scrolls to its focused account.
enum PushSettingsAccountFocus {

    /// The account to scroll to: the focused one once it is listed, and only
    /// the first time (pull to refresh or a toggle doesn't scroll again).
    static func target(_ focusedAccountId: String?, in accountIds: [String], didFocus: Bool) -> String? {
        guard !didFocus, let focusedAccountId, accountIds.contains(focusedAccountId) else { return nil }
        return focusedAccountId
    }
}
