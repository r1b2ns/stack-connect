import SwiftUI

/// The StackConnect Push pages after an update (full screen) as a launch
/// notice (level `announcement`, asked from the first `.active` until the
/// first move to the background).
///
/// The rules stay in `PushUpdatePromptViewModel` (once per install, onboarding
/// completed, iOS 17.2+, no subscription, nothing else on screen: its
/// `isBlocked` is the center's readiness, read again after the subscription
/// is read). `PushUpdatePromptCoordinator` captures the flow it presents.
@MainActor
final class PushUpdateLaunchNotice: LaunchNoticeProviding {

    let id = "pushUpdatePrompt"
    let level = LaunchNoticeLevel.announcement
    let trigger = LaunchNoticeTrigger.coldStart
    weak var center: LaunchNoticeCenter?

    private let viewModel: any PushUpdatePromptViewModelProtocol
    private let coordinator: PushUpdatePromptCoordinator

    init(
        viewModel: any PushUpdatePromptViewModelProtocol = PushUpdatePromptViewFactory.makeViewModel(),
        coordinator: PushUpdatePromptCoordinator = PushUpdatePromptCoordinator()
    ) {
        self.viewModel = viewModel
        self.coordinator = coordinator
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard coordinator.flow == nil else { return nil }
        await viewModel.evaluate(isBlocked: { !context.isReady() }, via: coordinator)
        guard coordinator.flow != nil else { return nil }
        return LaunchNotice(providerId: id, level: level, presentation: .fullScreenCover)
    }

    func didPresent(_ notice: LaunchNotice) {}

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {
        coordinator.dismiss()
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        guard let request = coordinator.flow else { return AnyView(EmptyView()) }
        let viewModel = viewModel
        return AnyView(
            PushOnboardingViewFactory.build(context: request.context, startStep: request.startStep) { result in
                viewModel.flowDidFinish(result)
                finish(.finished)
            }
        )
    }
}
