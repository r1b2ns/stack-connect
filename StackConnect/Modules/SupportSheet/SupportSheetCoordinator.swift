import SwiftUI
import UIKit

/// Where a support sheet's step 2 primary goes.
enum SupportSheetRoute: Equatable {
    /// A GitHub page (the contributing guide, the repository).
    case openURL(URL)
    /// StoreKit's review request (decision D2).
    case requestReview
    /// The StackConnect Push subscription flow (origin `.supportSheet`).
    case pushPlans
    /// The tip jar.
    case tipJar

    /// The route of `kind`'s primary.
    static func primary(of kind: SupportSheetKind) -> SupportSheetRoute {
        switch kind {
        case .openSource:     return .openURL(ProjectLinks.contributing)
        case .gitHubStar:     return .openURL(ProjectLinks.repository)
        case .appStoreRating: return .requestReview
        case .pushPlan:       return .pushPlans
        case .tipJar:         return .tipJar
        }
    }
}

/// How a route ended.
enum SupportSheetRouteOutcome: Equatable {
    /// Done at once (a link opened, the review requested): the sheet closes.
    case completed(SupportSheetRouteResult)
    /// A flow was presented over the sheet: the sheet closes when it ends
    /// (`SupportSheetViewModelProtocol.presentedFlowDidEnd()`), which reads
    /// its result from `SupportSheetRouting.presentedFlowResult`.
    case presented
}

/// What the primary's route led to (analytics `support_sheet_outcome`
/// `outcome`). Catalog values only.
enum SupportSheetRouteResult: String, Equatable, Sendable {
    /// A GitHub page was handed to the system (`openSource`, `gitHubStar`).
    case linkOpened = "link_opened"
    /// StoreKit's review request was made; StoreKit decides whether it shows
    /// (`appStoreRating`).
    case reviewRequested = "review_requested"
    /// The Push plans ended subscribed (or already were).
    case subscribed
    /// The Push plans ended with "Not now" or Close before subscribing.
    case declined
    /// The Push plans were not offered.
    case skipped
    /// The Push plans closed with no result reported.
    case closed
    /// The tip jar closed after a completed tip.
    case tipped
    /// The tip jar closed with no completed tip (cancelled, pending, failed
    /// or never tried).
    case noTip = "no_tip"

    init(_ result: PushOnboardingResult) {
        switch result {
        case .subscribed: self = .subscribed
        case .declined:   self = .declined
        case .skipped:    self = .skipped
        }
    }
}

/// What a flow presented over the support sheet is.
enum SupportSheetPresentation: Identifiable, Equatable {
    case pushPlans(PushSubscriptionFlowRequest)
    case tipJar

    var id: String {
        switch self {
        case .pushPlans(let request): return "pushPlans.\(request.id)"
        case .tipJar:                 return "tipJar"
        }
    }
}

/// Opens a route for the ViewModel.
@MainActor
protocol SupportSheetRouting: AnyObject {
    func open(_ route: SupportSheetRoute) async -> SupportSheetRouteOutcome
    /// How the flow presented by the last route ended; `nil` while none was
    /// presented.
    var presentedFlowResult: SupportSheetRouteResult? { get }
}

/// The support sheet's way out: GitHub links leave the app, the review is
/// StoreKit's, the Push plans and the tip jar are presented over the sheet
/// (`presentation`), which closes when they end. No module is pushed on
/// another stack: the sheet sits above every tab, so it owns what it opens.
@MainActor
final class SupportSheetCoordinator: ObservableObject, SupportSheetRouting {

    @Published var presentation: SupportSheetPresentation?

    /// StoreKit's review request, set by the view from
    /// `@Environment(\.requestReview)` (the only way to reach it in SwiftUI).
    var requestReview: (() -> Void)?

    private let openURL: @MainActor (URL) -> Void
    private let pushGate: any PushFeatureGating
    /// The flow presented over the sheet, and what it reported.
    private var presentedRoute: SupportSheetRoute?
    private var pushResult: PushOnboardingResult?
    private var didTip = false

    /// - Parameters:
    ///   - openURL: leaves the app; injected so tests check the URL.
    ///   - pushGate: the flow's context (accounts stored), with the origin
    ///     `.supportSheet`.
    init(openURL: @escaping @MainActor (URL) -> Void = { UIApplication.shared.open($0) },
         pushGate: any PushFeatureGating) {
        self.openURL = openURL
        self.pushGate = pushGate
    }

    func open(_ route: SupportSheetRoute) async -> SupportSheetRouteOutcome {
        switch route {
        case .openURL(let url):
            Log.print.info("[SupportSheet] Opening \(url.lastPathComponent, privacy: .public)")
            openURL(url)
            return .completed(.linkOpened)
        case .requestReview:
            Log.print.info("[SupportSheet] Requesting an App Store review")
            requestReview?()
            return .completed(.reviewRequested)
        case .pushPlans:
            let context = await pushGate.flowContext(origin: .supportSheet)
            Log.print.info("[SupportSheet] Presenting the StackConnect Push plans")
            presentedRoute = route
            presentation = .pushPlans(PushSubscriptionFlowRequest(context: context))
            return .presented
        case .tipJar:
            Log.print.info("[SupportSheet] Presenting the tip jar")
            presentedRoute = route
            presentation = .tipJar
            return .presented
        }
    }

    var presentedFlowResult: SupportSheetRouteResult? {
        switch presentedRoute {
        case .pushPlans: return pushResult.map(SupportSheetRouteResult.init) ?? .closed
        case .tipJar:    return didTip ? .tipped : .noTip
        case .openURL, .requestReview, nil: return nil
        }
    }

    /// The Push plans ended with `result`: closes them.
    func pushPlansDidEnd(_ result: PushOnboardingResult) {
        pushResult = result
        dismissPresentation()
    }

    /// A tip went through in the tip jar presented over the sheet.
    func tipDidComplete() {
        didTip = true
    }

    /// The flow presented over the sheet closed.
    func dismissPresentation() {
        presentation = nil
    }
}
