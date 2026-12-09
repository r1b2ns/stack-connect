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
            .codeReadOnlyTokenFlow(
                state.tokenFlow, host: center.host, purpose: .ci, account: center.account,
                onCloseSheet: { center.closeReadOnlySheet(updateToken: $0) },
                onSheetDismiss: { center.readOnlySheetDidDismiss() },
                onTokenUpdateFinished: { Task { await center.tokenUpdateDidFinish() } }
            )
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

// MARK: - Read-only token flow

/// What a write needs the token for: the read-only sheet names the right
/// permission.
enum CodeWritePurpose: Equatable {
    /// Restart, cancel or run CI.
    case ci
    /// Comment on, review or merge pull requests.
    case pullRequests
}

extension View {
    /// Presents `flow`: the "This token only reads" sheet (for `purpose`),
    /// then, after "Update Token", the account's reconnect wizard. The
    /// callbacks feed the owner's `CodeReadOnlyTokenFlow`.
    func codeReadOnlyTokenFlow(
        _ flow: CodeReadOnlyTokenFlow,
        host: CodeHostKind,
        purpose: CodeWritePurpose,
        account: AccountModel,
        onCloseSheet: @escaping (Bool) -> Void,
        onSheetDismiss: @escaping () -> Void,
        onTokenUpdateFinished: @escaping () -> Void
    ) -> some View {
        self
            .sheet(
                isPresented: Binding(
                    get: { flow.isShowingSheet },
                    set: { if !$0 { onCloseSheet(false) } }
                ),
                onDismiss: onSheetDismiss
            ) {
                CodeReadOnlyTokenSheet(host: host, purpose: purpose, onClose: onCloseSheet)
                    .presentationDetents([.medium, .large])
                    .stackFormSheet()
            }
            .fullScreenCover(isPresented: Binding(
                get: { flow.isShowingTokenUpdate },
                set: { if !$0, flow.isShowingTokenUpdate { onTokenUpdateFinished() } }
            )) {
                AccountWizardViewFactory.build(entry: .reconnect(account)) {
                    onTokenUpdateFinished()
                }
            }
    }
}

// MARK: - Read-only sheet

/// "This token only reads": what the host's token needs to restart, cancel
/// or run CI, or to comment on and review pull requests; "Update Token" and
/// "Not Now".
struct CodeReadOnlyTokenSheet: View {

    let host: CodeHostKind
    var purpose: CodeWritePurpose = .ci
    /// `true`: "Update Token"; `false`: "Not Now".
    let onClose: (Bool) -> Void

    var body: some View {
        StackPermissionNeededSheet(
            systemImage: "lock.fill",
            tint: host.providerType.color,
            title: CodeCIActionsCopy.readOnlyTitle,
            message: purpose == .ci ? CodeCIActionsCopy.readOnlyMessage(host) : CodeReviewCopy.readOnlyMessage(host),
            permission: purpose == .ci ? CodeCIActionsCopy.writePermission(host) : CodeReviewCopy.writePermission(host),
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
