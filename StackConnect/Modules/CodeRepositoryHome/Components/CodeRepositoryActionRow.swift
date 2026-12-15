import SwiftUI

/// The repository home's actions (Main board): Star (with the count in the
/// header), Watch, Fork · n and Project, each only where the host and the
/// flags allow; under them, while watching, what watching changes.
struct CodeRepositoryActionRow: View {

    @ObservedObject var center: CodeRepositoryActionCenter

    private var state: CodeRepositoryActionsState { center.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if state.canStar { buildStar() }
                if state.canWatch { buildWatch() }
                if state.canFork { buildFork() }
                if state.showsProject { buildProject() }
            }
            if state.showsWatchNote {
                Text(CodeRepositoryActionsCopy.watchNote(state.host))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .accessibilityIdentifier("codeRepositoryHome.watchNote")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("codeRepositoryHome.actions")
    }

    private func buildStar() -> some View {
        let isStarred = state.isStarred == true
        return StackTrackedButton(.starRepository, on: .codeRepositoryHome) {
            center.toggleStar()
        } label: {
            StackActionTileLabel(title: isStarred ? CodeRepositoryActionsCopy.starred : CodeRepositoryActionsCopy.star,
                                 systemImage: isStarred ? "star.fill" : "star", tint: isStarred ? .orange : .accentColor)
        }
        .buttonStyle(.plain)
        .disabled(state.isStarring)
        .accessibilityAddTraits(isStarred ? .isSelected : [])
        .accessibilityIdentifier("codeRepositoryHome.star")
    }

    private func buildWatch() -> some View {
        let isWatching = state.isWatching == true
        return StackTrackedButton(.watchRepository, on: .codeRepositoryHome) {
            center.toggleWatch()
        } label: {
            StackActionTileLabel(title: isWatching ? CodeRepositoryActionsCopy.watching : CodeRepositoryActionsCopy.watch,
                                 systemImage: isWatching ? "eye.fill" : "eye", tint: isWatching ? .green : .accentColor)
        }
        .buttonStyle(.plain)
        .disabled(state.isTogglingWatch)
        .accessibilityAddTraits(isWatching ? .isSelected : [])
        .accessibilityIdentifier("codeRepositoryHome.watch")
    }

    private func buildFork() -> some View {
        StackTrackedButton(.forkRepository, on: .codeRepositoryHome) {
            center.requestFork()
        } label: {
            StackActionTileLabel(
                title: state.forks.map { CodeRepositoryActionsCopy.forkCount(CodeRepositoryStatsRow.compact($0)) }
                    ?? CodeRepositoryActionsCopy.fork,
                systemImage: "arrow.triangle.branch"
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("codeRepositoryHome.fork")
    }

    private func buildProject() -> some View {
        StackTrackedButton(.repositoryProject, on: .codeRepositoryHome) {
            center.showProjects()
        } label: {
            StackActionTileLabel(title: state.isInProject ? CodeRepositoryActionsCopy.inProject : CodeRepositoryActionsCopy.project,
                                 systemImage: state.isInProject ? "square.stack.3d.up.fill" : "square.stack.3d.up",
                                 tint: state.isInProject ? .green : .accentColor)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(state.isInProject ? .isSelected : [])
        .accessibilityIdentifier("codeRepositoryHome.project")
    }
}

// MARK: - Presentation

extension View {
    /// Presents what `center` asks for: the fork sheet, the Add to Project
    /// sheet, "This token only reads" (then the token wizard) and the error
    /// alert. `onOpenFork` runs once the fork sheet is gone after "Open
    /// Fork".
    func codeRepositoryActions(_ center: CodeRepositoryActionCenter, onOpenFork: @escaping (CodeRepository) -> Void) -> some View {
        modifier(CodeRepositoryActionsModifier(center: center, onOpenFork: onOpenFork))
    }
}

private struct CodeRepositoryActionsModifier: ViewModifier {

    @ObservedObject var center: CodeRepositoryActionCenter
    let onOpenFork: (CodeRepository) -> Void

    private var state: CodeRepositoryActionsState { center.state }

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { center.fork }, set: { if $0 == nil { center.dismissFork() } }), onDismiss: {
                if let fork = center.forkToOpen {
                    center.didOpenFork()
                    onOpenFork(fork)
                }
            }) { fork in
                CodeForkSheet(viewModel: fork, onClose: { center.dismissFork() }, onOpenFork: { center.openFork($0) })
                    .presentationDetents([.large])
                    .stackFormSheet()
            }
            .sheet(isPresented: Binding(get: { state.isShowingProjects }, set: { if !$0 { center.dismissProjects() } })) {
                CodeRepositoryProjectsSheet(center: center)
                    .presentationDetents([.medium, .large])
                    .stackFormSheet()
            }
            .codeReadOnlyTokenFlow(
                state.tokenFlow, host: state.host, purpose: .discovery, account: center.account,
                repository: center.repository,
                onCloseSheet: { center.closeReadOnlySheet(updateToken: $0) },
                onSheetDismiss: { center.readOnlySheetDidDismiss() },
                onTokenUpdateFinished: { center.tokenUpdateDidFinish() }
            )
            .alert(
                CodeRepositoryActionsCopy.errorTitle,
                isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { center.dismissError() } }),
                presenting: state.errorMessage
            ) { _ in
                Button(String(localized: "OK")) { center.dismissError() }
            } message: { message in
                Text(message)
            }
    }
}
