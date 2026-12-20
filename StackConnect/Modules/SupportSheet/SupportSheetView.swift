import StoreKit
import SwiftUI

// MARK: - Factory

@MainActor
struct SupportSheetViewFactory {
    /// The sheet of `kind`; `context` and the callbacks are the launch
    /// notice's (`SupportSheetViewBuilding`).
    static func build(kind: SupportSheetKind, context: SupportSheetPresentationContext,
                      onNotNow: @escaping () -> Void, onPrimary: @escaping () -> Void,
                      onClose: @escaping () -> Void) -> some View {
        SupportSheetEntry(kind: kind, context: context, onNotNow: onNotNow, onPrimary: onPrimary, onClose: onClose)
    }
}

/// What `SupportSheetLaunchNotice` draws (registered in
/// `StackConnectApp.registerLaunchNotices`).
@MainActor
final class SupportSheetViewBuilder: SupportSheetViewBuilding {
    func makeSupportSheet(kind: SupportSheetKind, context: SupportSheetPresentationContext,
                          onNotNow: @escaping () -> Void, onPrimary: @escaping () -> Void,
                          onClose: @escaping () -> Void) -> AnyView {
        AnyView(SupportSheetViewFactory.build(kind: kind, context: context, onNotNow: onNotNow,
                                              onPrimary: onPrimary, onClose: onClose))
    }
}

// MARK: - Entry

private struct SupportSheetEntry: View {
    @StateObject private var coordinator: SupportSheetCoordinator
    @StateObject private var viewModel: SupportSheetViewModel

    init(kind: SupportSheetKind, context: SupportSheetPresentationContext, onNotNow: @escaping () -> Void,
         onPrimary: @escaping () -> Void, onClose: @escaping () -> Void) {
        let coordinator = SupportSheetCoordinator(pushGate: PushSubscriptionGate.live())
        _coordinator = StateObject(wrappedValue: coordinator)
        _viewModel = StateObject(wrappedValue: SupportSheetViewModel(
            kind: kind,
            router: coordinator,
            prices: LiveSupportSheetPriceLoader(),
            context: context,
            onNotNow: onNotNow,
            onPrimary: onPrimary,
            onClose: onClose
        ))
    }

    var body: some View {
        SupportSheetView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// A support sheet (plan `support-sheets.md` §2): two steps on
/// `StackTwoStepSheet`, presented by the launch notice center as a sheet
/// that can't be swiped away. The Push plans and the tip jar open over it.
///
/// Identifiers: `supportSheet.sheet`, `supportSheet.counter`,
/// `supportSheet.step.<n>`, `supportSheet.dot.<n>`, `supportSheet.primary`,
/// `supportSheet.secondary` (Not Now, step 2 only), `supportSheet.repositoryCard`,
/// `supportSheet.plans`, `supportSheet.tips`.
struct SupportSheetView<ViewModel: SupportSheetViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: SupportSheetCoordinator
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        buildSheet()
            .task { await viewModel.onAppear() }
            .onAppear {
                coordinator.requestReview = { [requestReview] in requestReview() }
            }
            .fullScreenCover(item: pushPlansBinding, onDismiss: viewModel.presentedFlowDidEnd) { request in
                buildPushPlans(request)
            }
            .sheet(isPresented: tipJarBinding, onDismiss: viewModel.presentedFlowDidEnd) {
                buildTipJar()
            }
    }

    // MARK: - Sheet

    private func buildSheet() -> some View {
        let uiState = viewModel.uiState
        let content = uiState.content
        return StackTwoStepSheet(
            step: uiState.step,
            stepCount: SupportSheetUiState.stepCount,
            stepLabel: uiState.stepLabel,
            content: .init(systemImage: uiState.kind.systemImage, eyebrow: content.eyebrow,
                           title: content.title, message: content.message),
            iconColor: uiState.kind.iconColor,
            primaryTitle: uiState.primaryTitle,
            secondaryTitle: uiState.secondaryTitle,
            identifierPrefix: "supportSheet",
            onSelectStep: { step in
                withAnimation(.snappy) { viewModel.selectStep(step) }
            },
            onPrimary: {
                Task {
                    await viewModel.primaryTapped()
                }
            },
            onSecondary: viewModel.notNowTapped
        ) {
            SupportSheetVisual(uiState: uiState)
        }
        .animation(.snappy, value: uiState.step)
    }

    // MARK: - Flows over the sheet

    private var pushPlansBinding: Binding<PushSubscriptionFlowRequest?> {
        Binding(
            get: {
                guard case .pushPlans(let request) = coordinator.presentation else { return nil }
                return request
            },
            set: { if $0 == nil { coordinator.dismissPresentation() } }
        )
    }

    private var tipJarBinding: Binding<Bool> {
        Binding(
            get: { coordinator.presentation == .tipJar },
            set: { if !$0 { coordinator.dismissPresentation() } }
        )
    }

    private func buildPushPlans(_ request: PushSubscriptionFlowRequest) -> some View {
        PushOnboardingViewFactory.build(context: request.context, startStep: request.startStep) { result in
            Log.print.info("[SupportSheet] Push plans ended: \(result.rawValue, privacy: .public)")
            coordinator.pushPlansDidEnd(result)
        }
    }

    private func buildTipJar() -> some View {
        NavigationStack {
            TipJarViewFactory.build(origin: .supportSheet, onCompletedTip: coordinator.tipDidComplete)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "support.sheet.tipJar.done", defaultValue: "Done",
                                      comment: "Tip jar opened from a support sheet: closes it.")) {
                            coordinator.dismissPresentation()
                        }
                        .accessibilityIdentifier("supportSheet.tipJar.done")
                    }
                }
        }
    }
}

// MARK: - Kind styling

extension SupportSheetKind {

    /// The SF Symbol of the sheet's icon tile.
    var systemImage: String {
        switch self {
        case .openSource:     return "chevron.left.forwardslash.chevron.right"
        case .gitHubStar:     return "star"
        case .appStoreRating: return "heart"
        case .pushPlan:       return "bell"
        case .tipJar:         return "cup.and.saucer"
        }
    }

    /// The icon tile's color.
    var iconColor: Color {
        switch self {
        case .openSource:     return .indigo
        case .gitHubStar:     return .orange
        case .appStoreRating: return .pink
        case .pushPlan:       return .blue
        case .tipJar:         return .brown
        }
    }
}
