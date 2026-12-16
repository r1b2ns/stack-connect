import SwiftUI

/// Which creation sheet is up: New Tag (with its first type) or New Release
/// (with a tag already picked).
enum CodeReleaseCreationSheet: Identifiable, Hashable {
    case newTag(CodeTagKind)
    case newRelease(prefilledTag: String?)

    var id: String {
        switch self {
        case .newTag(let kind):           return "tag.\(kind.rawValue)"
        case .newRelease(let prefilled):  return "release.\(prefilled ?? "-")"
        }
    }
}

extension View {
    /// Presents New Tag and New Release for `repository`, and chains them:
    /// New Tag's "Create Release with This Tag" opens New Release with the
    /// tag, Azure DevOps' "Create Annotated Tag" opens New Tag (annotated),
    /// "Open Release" calls `onOpenRelease` once the sheet is gone (the
    /// presenter pushes the release). Shared by Tags and Releases.
    func codeReleaseCreationSheets(_ sheet: Binding<CodeReleaseCreationSheet?>, repository: CodeRepository, account: AccountModel,
                                   onOpenRelease: @escaping (CodeRelease) -> Void) -> some View {
        modifier(CodeReleaseCreationSheetsModifier(sheet: sheet, repository: repository, account: account, onOpenRelease: onOpenRelease))
    }
}

private struct CodeReleaseCreationSheetsModifier: ViewModifier {

    @Binding var sheet: CodeReleaseCreationSheet?
    let repository: CodeRepository
    let account: AccountModel
    let onOpenRelease: (CodeRelease) -> Void
    /// The sheet that follows once this one is gone.
    @State private var next: CodeReleaseCreationSheet?
    @State private var releaseToOpen: CodeRelease?

    func body(content: Content) -> some View {
        content
            .sheet(item: $sheet, onDismiss: didDismiss) { presented in
                switch presented {
                case .newTag(let kind):
                    CodeNewTagViewFactory.build(repository: repository, account: account, kind: kind) { tagName in
                        next = .newRelease(prefilledTag: tagName)
                        sheet = nil
                    }
                case .newRelease(let prefilledTag):
                    CodeNewReleaseViewFactory.build(repository: repository, account: account, prefilledTag: prefilledTag) { release in
                        releaseToOpen = release
                        sheet = nil
                    } onCreateTag: {
                        next = .newTag(.annotated)
                        sheet = nil
                    }
                }
            }
    }

    private func didDismiss() {
        if let following = next {
            next = nil
            sheet = following
        } else if let release = releaseToOpen {
            releaseToOpen = nil
            onOpenRelease(release)
        }
    }
}
