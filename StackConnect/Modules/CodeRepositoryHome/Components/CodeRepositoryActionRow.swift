import SwiftUI

/// The repository home's actions (Main board): a square Star, a wide
/// "Add to Project" taking the width left, a square Fork and a square
/// Watch, each only where the host and the flags allow (counts live in the
/// stats row above); under them, while watching, what watching changes.
struct CodeRepositoryActionRow: View {

    @ObservedObject var center: CodeRepositoryActionCenter

    private var state: CodeRepositoryActionsState { center.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if state.canStar { buildStar() }
                if state.showsProject { buildProject() }
                if state.canFork { buildFork() }
                if state.canWatch { buildWatch() }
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

    /// Without the wide Project button the icon buttons share the width.
    private var iconsExpand: Bool { !state.showsProject }

    private func buildStar() -> some View {
        let look = CodeRepositoryActionAppearance.star(state)
        return StackTrackedButton(.starRepository, on: .codeRepositoryHome) {
            center.toggleStar()
        } label: {
            buildLabel(look)
        }
        .buttonStyle(.plain)
        .disabled(state.isStarring)
        .accessibility(look)
        .accessibilityIdentifier("codeRepositoryHome.star")
    }

    private func buildWatch() -> some View {
        let look = CodeRepositoryActionAppearance.watch(state)
        return StackTrackedButton(.watchRepository, on: .codeRepositoryHome) {
            center.toggleWatch()
        } label: {
            buildLabel(look)
        }
        .buttonStyle(.plain)
        .disabled(state.isTogglingWatch)
        .accessibility(look)
        .accessibilityIdentifier("codeRepositoryHome.watch")
    }

    private func buildFork() -> some View {
        let look = CodeRepositoryActionAppearance.fork(state)
        return StackTrackedButton(.forkRepository, on: .codeRepositoryHome) {
            center.requestFork()
        } label: {
            buildLabel(look)
        }
        .buttonStyle(.plain)
        .accessibility(look)
        .accessibilityIdentifier("codeRepositoryHome.fork")
    }

    private func buildProject() -> some View {
        let look = CodeRepositoryActionAppearance.project(state)
        return StackTrackedButton(.repositoryProject, on: .codeRepositoryHome) {
            center.showProjects()
        } label: {
            buildLabel(look)
        }
        .buttonStyle(.plain)
        .accessibility(look)
        .accessibilityIdentifier("codeRepositoryHome.project")
    }

    private func buildLabel(_ look: CodeRepositoryActionAppearance) -> some View {
        StackHeaderActionLabel(title: look.title, systemImage: look.systemImage, tint: look.tint,
                               titleTint: look.title == nil ? nil : .primary,
                               isBusy: look.isBusy, expands: iconsExpand)
    }
}

private extension View {
    /// The button's spoken name (icon-only buttons have no text) and its
    /// selected state (starred, watching, in a project).
    func accessibility(_ look: CodeRepositoryActionAppearance) -> some View {
        accessibilityLabel(look.accessibilityLabel)
            .accessibilityAddTraits(look.isSelected ? .isSelected : [])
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
