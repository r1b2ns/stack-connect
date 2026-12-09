import SwiftUI

// MARK: - Presentation

extension View {
    /// Presents what `center` asks for: the action's confirmation, the "This
    /// token only reads" sheet, the "Update Token" wizard of the account,
    /// the error alert and the toast.
    func codeCIActions(_ center: CodeCIActionCenter) -> some View {
        modifier(CodeCIActionsModifier(center: center))
    }
}

private struct CodeCIActionsModifier: ViewModifier {

    @ObservedObject var center: CodeCIActionCenter

    private var state: CodeCIActionState { center.state }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                state.confirmation?.title ?? "",
                isPresented: Binding(
                    get: { state.confirmation != nil },
                    set: { if !$0, state.confirmation != nil { center.cancelConfirmation() } }
                ),
                titleVisibility: .visible,
                presenting: state.confirmation
            ) { confirmation in
                Button(confirmation.confirmTitle, role: confirmation.isDestructive ? .destructive : nil) {
                    center.confirm()
                }
                .accessibilityIdentifier("codeCI.confirm")
                Button(confirmation.kind == .cancel ? CodeCIActionsCopy.keepRunning : CodeCIActionsCopy.cancel, role: .cancel) {
                    center.cancelConfirmation()
                }
            } message: { confirmation in
                Text(confirmation.message)
            }
            .sheet(
                isPresented: Binding(
                    get: { state.isShowingReadOnlySheet },
                    set: { if !$0 { center.closeReadOnlySheet(updateToken: false) } }
                ),
                onDismiss: { center.readOnlySheetDidDismiss() }
            ) {
                CodeReadOnlyTokenSheet(host: center.host) { updateToken in
                    center.closeReadOnlySheet(updateToken: updateToken)
                }
                .presentationDetents([.medium, .large])
                .stackFormSheet()
            }
            .fullScreenCover(isPresented: Binding(
                get: { state.isShowingTokenUpdate },
                set: { if !$0, state.isShowingTokenUpdate { Task { await center.tokenUpdateDidFinish() } } }
            )) {
                AccountWizardViewFactory.build(entry: .reconnect(center.account)) {
                    Task { await center.tokenUpdateDidFinish() }
                }
            }
            .alert(
                String(localized: "code.write.error.title", defaultValue: "Couldn't Do It",
                       comment: "Code navigation: title of the alert when a CI restart, cancel or run failed."),
                isPresented: Binding(
                    get: { state.errorMessage != nil },
                    set: { if !$0 { center.dismissError() } }
                ),
                presenting: state.errorMessage
            ) { _ in
                Button(String(localized: "OK")) { center.dismissError() }
            } message: { message in
                Text(message)
            }
            .toast(message: Binding(
                get: { state.toast },
                set: { if $0 == nil { center.dismissToast() } }
            ))
    }
}

// MARK: - Read-only sheet

/// "This token only reads": what the host's token needs to restart, cancel
/// or run CI, "Update Token" and "Not Now".
struct CodeReadOnlyTokenSheet: View {

    let host: CodeHostKind
    /// `true`: "Update Token"; `false`: "Not Now".
    let onClose: (Bool) -> Void

    var body: some View {
        StackPermissionNeededSheet(
            systemImage: "lock.fill",
            tint: host.providerType.color,
            title: CodeCIActionsCopy.readOnlyTitle,
            message: CodeCIActionsCopy.readOnlyMessage(host),
            permission: CodeCIActionsCopy.writePermission(host),
            primaryTitle: CodeCIActionsCopy.updateToken,
            secondaryTitle: CodeCIActionsCopy.notNow,
            primaryButton: .updateToken,
            secondaryButton: .notNow,
            screen: .codeReadOnlyToken,
            onPrimary: { onClose(true) },
            onSecondary: { onClose(false) }
        )
        .accessibilityIdentifier("codeCI.readOnlySheet")
    }
}
