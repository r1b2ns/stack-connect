import SwiftUI

/// Builds the support sheet of a kind (`Modules/SupportSheet`,
/// `SupportSheetViewBuilder`). The sheet disables swipe-to-dismiss itself.
@MainActor
protocol SupportSheetViewBuilding: AnyObject {
    /// - Parameters:
    ///   - onNotNow: "Not Now" on either step: records it and closes the
    ///     sheet.
    ///   - onPrimary: the primary of step 2 was tapped: retires the kind,
    ///     whatever happens next. Does not close the sheet, so a flow it
    ///     opens (the Push plans, the tip jar) can be presented over it.
    ///   - onClose: the primary's route ended (a link opened, the review
    ///     requested, the flow it opened closed): closes the sheet.
    func makeSupportSheet(kind: SupportSheetKind, onNotNow: @escaping () -> Void,
                          onPrimary: @escaping () -> Void, onClose: @escaping () -> Void) -> AnyView
}

/// The support sheets as a launch notice (level `support`, asked after a
/// successful foreground sync until the next move to the background). The
/// rules live in `SupportSheetScheduler`; the center adds "nothing of higher
/// priority showed in this launch" and "one promo per launch".
///
/// Without a view builder (`viewBuilder == nil`) the provider is inert: it
/// publishes the kind the scheduler would pick (`chosenKind`, logged) but
/// presents nothing and records nothing. With the `supportSheets` flag OFF
/// the scheduler picks nothing at all (unless DEBUG `-SupportSheetForce`).
@MainActor
final class SupportSheetLaunchNotice: ObservableObject, LaunchNoticeProviding {

    let id = "supportSheet"
    let level = LaunchNoticeLevel.support
    let trigger = LaunchNoticeTrigger.successfulSync
    weak var center: LaunchNoticeCenter?

    /// The kind picked by the last evaluation (shown, or only chosen while no
    /// view builder is set).
    @Published private(set) var chosenKind: SupportSheetKind?

    private let scheduler: SupportSheetScheduler
    private let viewBuilder: (any SupportSheetViewBuilding)?
    private var presentedKind: SupportSheetKind?

    init(scheduler: SupportSheetScheduler, viewBuilder: (any SupportSheetViewBuilding)? = nil) {
        self.scheduler = scheduler
        self.viewBuilder = viewBuilder
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard let kind = await scheduler.nextKind(), context.isReady() else { return nil }
        chosenKind = kind
        guard viewBuilder != nil else {
            Log.print.info("[SupportSheets] Would show \(kind.rawValue, privacy: .public) (no sheet UI yet)")
            return nil
        }
        presentedKind = kind
        return LaunchNotice(providerId: id, level: level, presentation: .sheet)
    }

    func didPresent(_ notice: LaunchNotice) {
        guard let presentedKind else { return }
        scheduler.didPresent(presentedKind)
    }

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {
        // Already at the end of the queue since `didPresent`: an unseen or
        // swiped-away sheet needs nothing more.
        presentedKind = nil
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        guard let kind = presentedKind, let viewBuilder else { return AnyView(EmptyView()) }
        let scheduler = scheduler
        return viewBuilder.makeSupportSheet(
            kind: kind,
            onNotNow: {
                scheduler.notNow(kind)
                finish(.finished)
            },
            onPrimary: {
                scheduler.primaryTapped(kind)
            },
            onClose: {
                finish(.finished)
            }
        )
    }
}
