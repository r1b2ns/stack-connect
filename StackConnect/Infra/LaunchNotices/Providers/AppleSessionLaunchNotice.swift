import Combine
import SwiftUI

/// The Apple ID "sign in again" sheet as a launch notice (level `required`:
/// always shown, one at a time, after any other notice).
///
/// The rules stay in `AppleSessionPromptViewModel` (the expiry notification,
/// the automatic sign-in first, "Not Now" for the launch). The provider only
/// asks the center for a slot when the view model raises a prompt, and ends
/// the notice when the prompt goes away by itself (sign-in finished, the
/// automatic sign-in succeeded). A swipe down counts as "Not Now".
@MainActor
final class AppleSessionLaunchNotice: LaunchNoticeProviding {

    let id = "appleSession"
    let level = LaunchNoticeLevel.required
    let trigger = LaunchNoticeTrigger.anyTime
    weak var center: LaunchNoticeCenter?

    let viewModel: AppleSessionPromptViewModel
    private var shown: LaunchNotice?
    private var presentedPrompt: AppleSessionPrompt?
    private var cancellable: AnyCancellable?

    init(viewModel: AppleSessionPromptViewModel) {
        self.viewModel = viewModel
        // `@Published` emits before the value is stored: read the emitted one.
        cancellable = viewModel.$uiState
            .map(\.prompt)
            .removeDuplicates()
            .sink { [weak self] prompt in
                self?.promptDidChange(prompt)
            }
    }

    private func promptDidChange(_ prompt: AppleSessionPrompt?) {
        if prompt != nil {
            if shown == nil { center?.setNeedsEvaluation() }
        } else if let shown {
            center?.finish(shown, outcome: .finished)
        }
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard shown == nil, let prompt = viewModel.uiState.prompt else { return nil }
        presentedPrompt = prompt
        return LaunchNotice(providerId: id, level: level, presentation: .sheet)
    }

    func didPresent(_ notice: LaunchNotice) {
        shown = notice
    }

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {
        shown = nil
        presentedPrompt = nil
        // A swipe down counts as "Not Now": no new prompt this launch.
        if outcome == .dismissed, viewModel.uiState.prompt != nil {
            viewModel.notNow()
        }
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        guard let prompt = presentedPrompt ?? viewModel.uiState.prompt else { return AnyView(EmptyView()) }
        return AnyView(AppleSessionPromptView(viewModel: viewModel, prompt: prompt))
    }
}
