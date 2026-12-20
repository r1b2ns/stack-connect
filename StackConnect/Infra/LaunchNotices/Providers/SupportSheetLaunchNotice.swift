import Combine
import StackProtocols
import SwiftUI

/// Builds the support sheet of a kind (`Modules/SupportSheet`,
/// `SupportSheetViewBuilder`). The sheet disables swipe-to-dismiss itself.
@MainActor
protocol SupportSheetViewBuilding: AnyObject {
    /// - Parameters:
    ///   - context: the presentation's counters, for analytics.
    ///   - onNotNow: "Not Now" (step 2): records it and closes the sheet.
    ///   - onPrimary: the primary of step 2 was tapped: retires the kind,
    ///     whatever happens next. Does not close the sheet, so a flow it
    ///     opens (the Push plans, the tip jar) can be presented over it.
    ///   - onClose: the primary's route ended (a link opened, the review
    ///     requested, the flow it opened closed): closes the sheet.
    func makeSupportSheet(kind: SupportSheetKind, context: SupportSheetPresentationContext,
                          onNotNow: @escaping () -> Void, onPrimary: @escaping () -> Void,
                          onClose: @escaping () -> Void) -> AnyView
}

/// The support sheets as a launch notice (level `support`, asked from the
/// first `.active` of the process until the first move to the background: it
/// does not wait for a sync). The rules live in `SupportSheetScheduler`; the
/// center adds readiness, "nothing of higher priority showed in this launch"
/// and "one promo per launch".
///
/// The `supportSheets` flag may only turn ON once Remote Config fetched
/// (`flagChanges`): each change asks the center for a new evaluation, so the
/// sheet still gets its chance inside the cold start window.
///
/// Without a view builder (`viewBuilder == nil`) the provider is inert: it
/// publishes the kind the scheduler would pick (`chosenKind`, logged) but
/// presents nothing and records nothing. With the `supportSheets` flag OFF
/// the scheduler picks nothing at all (unless DEBUG `-SupportSheetForce`).
@MainActor
final class SupportSheetLaunchNotice: ObservableObject, LaunchNoticeProviding {

    let id = "supportSheet"
    let level = LaunchNoticeLevel.support
    let trigger = LaunchNoticeTrigger.coldStart
    weak var center: LaunchNoticeCenter?

    /// The kind picked by the last evaluation (shown, or only chosen while no
    /// view builder is set).
    @Published private(set) var chosenKind: SupportSheetKind?

    private let scheduler: SupportSheetScheduler
    private let viewBuilder: (any SupportSheetViewBuilding)?
    private let analytics: AnalyticsTracking
    private var presentedKind: SupportSheetKind?
    private var presentedContext: SupportSheetPresentationContext?
    private var flagChangesCancellable: AnyCancellable?

    /// - Parameter flagChanges: the remote feature flags changed
    ///   (`FeatureFlagsStore.changes`); `nil` observes nothing.
    init(scheduler: SupportSheetScheduler, viewBuilder: (any SupportSheetViewBuilding)? = nil,
         flagChanges: AnyPublisher<Void, Never>? = nil, analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.scheduler = scheduler
        self.viewBuilder = viewBuilder
        self.analytics = analytics
        flagChangesCancellable = flagChanges?.sink { [weak self] in
            // Outside the cold start window the center asks nothing anyway.
            self?.center?.setNeedsEvaluation()
        }
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        guard let kind = await scheduler.nextKind(), context.isReady() else { return nil }
        chosenKind = kind
        guard viewBuilder != nil else {
            Log.print.info("[SupportSheets] Would show \(kind.rawValue, privacy: .public) (no sheet UI yet)")
            return nil
        }
        presentedKind = kind
        // Read before `didPresent` counts this presentation.
        presentedContext = scheduler.presentationContext(for: kind)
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
        presentedContext = nil
    }

    /// Reports a sheet the previous run left unanswered (the app killed with
    /// it up: `support_sheet_abandoned`), once. Call once at launch, before
    /// any sheet of this run is presented.
    func reportUnansweredSheetIfNeeded() {
        guard let kind = scheduler.takeUnansweredKind() else { return }
        Log.print.info("[SupportSheets] \(kind.rawValue, privacy: .public) was left unanswered last run")
        analytics.track(.supportSheetAbandoned(kind: kind))
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        guard let kind = presentedKind, let viewBuilder else { return AnyView(EmptyView()) }
        let scheduler = scheduler
        return viewBuilder.makeSupportSheet(
            kind: kind,
            context: presentedContext ?? scheduler.presentationContext(for: kind),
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
