import SwiftUI

// MARK: - Presentation

extension View {
    /// Presents, for the whole screen, what `center` asks for besides the
    /// confirmation: the "This token only reads" sheet, the "Update Token"
    /// wizard of the account, the error alert and the toast. Each write
    /// button carries its own `.codeCIConfirmation(_:for:)`.
    func codeCIActions(_ center: CodeCIActionCenter) -> some View {
        modifier(CodeCIActionsModifier(center: center))
    }

    /// The confirmation of `kind`, anchored to this view: attach it to the
    /// button that requests it (Restart Failed, Restart All, Cancel Run), so
    /// on iOS 26 the popover points at the tapped button instead of the top
    /// of the screen.
    func codeCIConfirmation(_ center: CodeCIActionCenter, for kind: CodeCIConfirmation.Kind) -> some View {
        modifier(CodeCIConfirmationModifier(center: center, kind: kind))
    }
}

private struct CodeCIConfirmationModifier: ViewModifier {

    @ObservedObject var center: CodeCIActionCenter
    let kind: CodeCIConfirmation.Kind

    func body(content: Content) -> some View {
        content
            .stackConfirmationDialog(
                center.state.confirmation(for: kind)?.stackConfirmation,
                isPresented: Binding(
                    get: { center.state.isConfirming(kind) },
                    // Also written after Confirm cleared it: only a dismissal
                    // of the confirmation still on screen cancels.
                    set: { if !$0, center.state.isConfirming(kind) { center.cancelConfirmation() } }
                ),
                onConfirm: { center.confirm() }
            )
    }
}

private struct CodeCIActionsModifier: ViewModifier {

    @ObservedObject var center: CodeCIActionCenter

    private var state: CodeCIActionState { center.state }

    func body(content: Content) -> some View {
        content
            .codeReadOnlyTokenFlow(
                state.tokenFlow, host: center.host, purpose: .ci, account: center.account,
                repository: center.runner.repository,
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
    /// Send a review (the review sheet): also says nothing was lost.
    case review
    /// Merge a pull request (the merge sheet): the merge's permissions,
    /// and that nothing was merged.
    case merge
    /// Turn push on for a repository (Settings › Push, Azure DevOps): the
    /// service hook and approval scopes.
    case push
    /// Star, watch or fork a repository (plan
    /// `code-repositories-and-feed.md`, phase 4): the user's own scopes.
    case discovery
    /// Create, edit, close or comment on issues / work items (plan phase
    /// 5). Its own purpose rather than `.discovery`: the permission differs
    /// (GitHub "Issues", Azure DevOps "Work Items"). No "Ask an Admin"
    /// (no permission request kind for issues yet).
    case issues
    /// Mark notifications read / To-Do items done (plan phase 6): GitHub's
    /// classic `notifications` scope, GitLab's `api`.
    case inbox
    /// Create a tag (Code › Tags "+"): the repository's contents.
    case tags
    /// Create a release (Code › Releases "+"): the repository's contents.
    case releases
    /// Change repository settings (repository home "…" › Repository
    /// Settings): admin-level permissions.
    case settings

    /// The read-only sheet's message for `host`.
    func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch self {
        case .ci:           return CodeCIActionsCopy.readOnlyMessage(host)
        case .pullRequests: return CodeReviewCopy.readOnlyMessage(host)
        case .review:       return CodeReviewCopy.readOnlyMessage(host) + "\n\n" + CodeReviewCopy.reviewNotSent
        case .merge:        return CodeMergeCopy.readOnlyMessage(host)
        case .push:         return PushSettingsCopy.pushScopesMessage(host)
        case .discovery:    return CodeRepositoryActionsCopy.readOnlyMessage(host)
        case .issues:       return CodeIssuesCopy.readOnlyMessage(host)
        case .inbox:        return CodeFeedCopy.readOnlyMessage(host)
        case .tags:         return CodeReleaseCreationCopy.readOnlyTags(host)
        case .releases:     return CodeReleaseCreationCopy.readOnlyReleases(host)
        case .settings:     return CodeRepositorySettingsCopy.readOnlyMessage(host)
        }
    }

    /// The role an admin grants for this write ("Ask an Admin" on the
    /// read-only sheet). A 403 on a write may be the token or the person's
    /// role in the repository, so both fixes are offered. `nil` for `.push`:
    /// that sheet is only about the token's own scopes, which the person
    /// changes themselves (an admin can't). `nil` for `.discovery` too:
    /// stars, watching and forks are the person's own; and for `.issues`
    /// (the token's scope is what's usually missing).
    var permissionKind: CodeHostPermissionKind? {
        switch self {
        case .ci:                    return .runPipelines
        case .pullRequests, .review: return .reviewPullRequests
        case .merge:                 return .mergePullRequests
        case .push, .discovery, .issues, .inbox, .tags, .releases, .settings: return nil
        }
    }

    /// The request "Ask an Admin" shares for `repository`; `nil` without a
    /// repository or for `.push`.
    func permissionRequest(for repository: CodeRepository?) -> CodeHostPermissionRequest? {
        guard let repository, let kind = permissionKind else { return nil }
        return CodeHostPermissionRequest(kind: kind, repository: repository)
    }

    /// The permission's own name on `host`.
    func writePermission(_ host: CodeHostKind) -> String {
        switch self {
        case .ci:                    return CodeCIActionsCopy.writePermission(host)
        case .pullRequests, .review: return CodeReviewCopy.writePermission(host)
        case .merge:                 return CodeMergeCopy.writePermission(host)
        case .push:                  return PushSettingsCopy.pushScopes(host)
        case .discovery:             return CodeRepositoryActionsCopy.writePermission(host)
        case .issues:                return CodeIssuesCopy.writePermission(host)
        case .inbox:                 return CodeFeedCopy.writePermission(host)
        case .tags, .releases:       return CodeReleaseCreationCopy.writePermission(host)
        case .settings:              return CodeRepositorySettingsCopy.writePermission(host)
        }
    }
}

extension View {
    /// Presents `flow`: the "This token only reads" sheet (for `purpose`),
    /// then, after "Update Token", the account's reconnect wizard (none
    /// without `account`). The callbacks feed the owner's
    /// `CodeReadOnlyTokenFlow`. With `repository`, the sheet also offers
    /// "Ask an Admin" (`CodeWritePurpose.permissionRequest(for:)`).
    func codeReadOnlyTokenFlow(
        _ flow: CodeReadOnlyTokenFlow,
        host: CodeHostKind,
        purpose: CodeWritePurpose,
        account: AccountModel?,
        repository: CodeRepository? = nil,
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
                CodeReadOnlyTokenSheet(host: host, purpose: purpose, repository: repository, onClose: onCloseSheet)
                    .presentationDetents([.medium, .large])
                    .stackFormSheet()
            }
            .fullScreenCover(isPresented: Binding(
                get: { flow.isShowingTokenUpdate },
                set: { if !$0, flow.isShowingTokenUpdate { onTokenUpdateFinished() } }
            )) {
                if let account {
                    AccountWizardViewFactory.build(entry: .reconnect(account), source: .code) {
                        onTokenUpdateFinished()
                    }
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
    /// The repository written to: "Ask an Admin" names it.
    var repository: CodeRepository? = nil
    /// `true`: "Update Token"; `false`: "Not Now".
    let onClose: (Bool) -> Void

    var body: some View {
        StackPermissionNeededSheet(
            systemImage: "lock.fill",
            tint: host.providerType.color,
            title: CodeCIActionsCopy.readOnlyTitle,
            message: purpose.readOnlyMessage(host),
            permission: purpose.writePermission(host),
            primaryTitle: CodeCIActionsCopy.updateToken,
            secondaryTitle: CodeCIActionsCopy.notNow,
            primaryButton: .updateToken,
            secondaryButton: .notNow,
            screen: .codeReadOnlyToken,
            onPrimary: { onClose(true) },
            onSecondary: { onClose(false) },
            permissionRequest: purpose.permissionRequest(for: repository)
        )
        .accessibilityIdentifier("codeCI.readOnlySheet")
    }
}
