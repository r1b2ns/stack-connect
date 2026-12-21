import Combine
import SwiftUI

/// The onboarding (full screen) as a launch notice (level `onboarding`).
///
/// Same rules as before the center: shown on a fresh install (decided at
/// launch by `StackConnectApp`, the DEBUG fake data mode only with
/// `-StackFakeShowOnboarding YES`), and again after Settings › "Delete All
/// Accounts" (`AppResetSession`) unless the fake data mode runs. Its end,
/// finished or skipped, marks the welcome as seen, the current version's
/// release notes as seen and the push prompt after an update as shown.
@MainActor
final class OnboardingLaunchNotice: LaunchNoticeProviding {

    let id = "onboarding"
    let level = LaunchNoticeLevel.onboarding
    let trigger = LaunchNoticeTrigger.anyTime
    weak var center: LaunchNoticeCenter?

    /// The onboarding waits for its slot.
    private(set) var isPending: Bool
    private let defaults: UserDefaults
    private let releaseNotesPresenter: ReleaseNotesPresenter
    private let pushUpdatePrompt: PushUpdatePromptStoring
    private let isFakeDataMode: Bool
    /// Told while the onboarding is pending: a backup received meanwhile
    /// opens inside it, not under its cover.
    private let backupImport: BackupImportPresenter?
    private var resetCancellable: AnyCancellable?

    /// - Parameters:
    ///   - isPending: shown at this launch.
    ///   - resets: a new app session after "Delete All Accounts".
    init(
        isPending: Bool,
        defaults: UserDefaults = .standard,
        releaseNotesPresenter: ReleaseNotesPresenter = ReleaseNotesPresenter(),
        pushUpdatePrompt: PushUpdatePromptStoring = PushUpdatePromptPreferences(),
        isFakeDataMode: Bool,
        resets: AnyPublisher<Void, Never>,
        backupImport: BackupImportPresenter? = nil
    ) {
        self.isPending = isPending
        self.backupImport = backupImport
        backupImport?.isOnboardingExpected = isPending
        self.defaults = defaults
        self.releaseNotesPresenter = releaseNotesPresenter
        self.pushUpdatePrompt = pushUpdatePrompt
        self.isFakeDataMode = isFakeDataMode
        resetCancellable = resets.sink { [weak self] in self?.appDataDidReset() }
    }

    /// Settings › "Delete All Accounts" left the app as freshly installed:
    /// the onboarding shows again (never over fake data).
    func appDataDidReset() {
        let shows = StackConnectApp.showsOnboardingAfterReset(
            hasSeenWelcome: defaults.bool(forKey: StackConnectApp.hasSeenWelcomeKey),
            isFakeDataMode: isFakeDataMode
        )
        guard shows else { return }
        isPending = true
        backupImport?.isOnboardingExpected = true
        center?.setNeedsEvaluation()
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard isPending else { return nil }
        return LaunchNotice(providerId: id, level: level, presentation: .fullScreenCover)
    }

    func didPresent(_ notice: LaunchNotice) {
        isPending = false
    }

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {}

    /// Finished or skipped: done for good. A fresh install already saw what
    /// is new, so the current version's release notes don't follow, and the
    /// push pages were offered inside it: the prompt after an update is for
    /// earlier users only.
    func markCompleted() {
        defaults.set(true, forKey: StackConnectApp.hasSeenWelcomeKey)
        releaseNotesPresenter.markAsSeen()
        pushUpdatePrompt.markShown()
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        AnyView(OnboardingFlowViewFactory.build { [weak self] in
            self?.backupImport?.onboardingDidEnd()
            self?.markCompleted()
            finish(.finished)
        })
    }
}
