import SwiftUI

/// The release notes (sheet, not dismissable) as a launch notice (level
/// `whatsNew`).
///
/// Same rules as before the center: decided once at launch by
/// `StackConnectApp` (welcome already seen, notes bundled for this version and
/// not seen yet, never in the DEBUG fake data mode). Closing them marks the
/// version as seen and the welcome as seen (so the onboarding never follows).
@MainActor
final class ReleaseNotesLaunchNotice: LaunchNoticeProviding {

    let id = "releaseNotes"
    let level = LaunchNoticeLevel.whatsNew
    let trigger = LaunchNoticeTrigger.anyTime
    weak var center: LaunchNoticeCenter?

    private(set) var isPending: Bool
    private let releaseNotes: ReleaseNotes?
    private let presenter: ReleaseNotesPresenter
    private let defaults: UserDefaults

    init(
        releaseNotes: ReleaseNotes?,
        isPending: Bool,
        presenter: ReleaseNotesPresenter = ReleaseNotesPresenter(),
        defaults: UserDefaults = .standard
    ) {
        self.releaseNotes = releaseNotes
        self.isPending = isPending && releaseNotes != nil
        self.presenter = presenter
        self.defaults = defaults
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard isPending else { return nil }
        return LaunchNotice(providerId: id, level: level, presentation: .sheet)
    }

    func didPresent(_ notice: LaunchNotice) {
        isPending = false
    }

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {}

    /// "Continue": the version's notes are seen, and so is the welcome.
    func markSeen() {
        presenter.markAsSeen()
        // Showing the release notes also completes onboarding, so the
        // onboarding won't appear afterwards.
        defaults.set(true, forKey: StackConnectApp.hasSeenWelcomeKey)
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        guard let releaseNotes else { return AnyView(EmptyView()) }
        return AnyView(
            ReleaseNotesView(releaseNotes: releaseNotes) { [weak self] in
                self?.markSeen()
                finish(.finished)
            }
            .interactiveDismissDisabled(true)
        )
    }
}
