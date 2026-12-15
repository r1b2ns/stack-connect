import SwiftUI

// MARK: - Factory

/// The onboarding's StackConnect Push pages (plan `push-subscription.md`,
/// prototype `push/Main.dc.html`), shown by the onboarding between Projects
/// and the app lock. `onFinish` gets how they ended.
@MainActor
struct PushOnboardingViewFactory {
    static func build(context: PushOnboardingContext,
                      startStep: PushOnboardingStep = .live,
                      dependencies: PushOnboardingDependencies? = nil,
                      onFinish: @escaping (PushOnboardingResult) -> Void) -> some View {
        PushOnboardingEntry(context: context, startStep: startStep, dependencies: dependencies ?? .current(), onFinish: onFinish)
    }
}

// MARK: - Entry

private struct PushOnboardingEntry: View {
    @StateObject private var coordinator: PushOnboardingCoordinator
    @StateObject private var viewModel: PushOnboardingViewModel

    init(context: PushOnboardingContext, startStep: PushOnboardingStep, dependencies: PushOnboardingDependencies,
         onFinish: @escaping (PushOnboardingResult) -> Void) {
        _coordinator = StateObject(wrappedValue: PushOnboardingCoordinator(onFinish: onFinish))
        _viewModel = StateObject(wrappedValue: PushOnboardingViewModel(context: context, startStep: startStep, dependencies: dependencies))
    }

    var body: some View {
        PushOnboardingView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct PushOnboardingView<ViewModel: PushOnboardingViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: PushOnboardingCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: PushOnboardingUiState { viewModel.uiState }

    var body: some View {
        VStack(spacing: 0) {
            buildHeader()
            ScrollView {
                buildStep()
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
            }
            .id(state.step)
            .accessibilityIdentifier(state.step.accessibilityIdentifier)
            buildActionBar()
                .frame(maxWidth: 600)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .environment(\.analyticsScreen, state.step.analyticsScreen)
        .task { await viewModel.start() }
        .onChange(of: state.result) { _, result in
            if let result { coordinator.finish(result) }
        }
    }

    // MARK: - Header

    /// Back (from page 2 to the paywall), the four progress dots, no Skip.
    private func buildHeader() -> some View {
        HStack {
            Group {
                if state.canGoBack {
                    Button {
                        withAnimation(reduceMotion ? nil : .default) { viewModel.back() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.backward")
                                .fontWeight(.semibold)
                            Text(PushOnboardingCopy.back)
                        }
                    }
                    .accessibilityIdentifier("pushOnboarding.back")
                }
            }
            .frame(minWidth: 80, alignment: .leading)

            Spacer(minLength: 8)

            StackStepProgressBar(current: state.step.filledDots, total: PushOnboardingStep.dotCount,
                                 accessibilityText: PushOnboardingCopy.progressLabel(page: state.step.progressPage,
                                                                                     of: PushOnboardingStep.dotCount),
                                 tint: .pushOnboardingPurple)
                .accessibilityIdentifier("pushOnboarding.progress")

            Spacer(minLength: 8)

            Color.clear.frame(width: 80, height: 1)
        }
        .font(.body)
        .padding(.horizontal, 20)
        .frame(minHeight: 44)
        .padding(.top, 8)
    }

    // MARK: - Steps

    @ViewBuilder
    private func buildStep() -> some View {
        switch state.step {
        case .live:
            PushOnboardingLivePageView(example: state.intro)
        case .alerts:
            PushOnboardingAlertsPageView(alerts: state.alerts)
        case .privacy:
            PushOnboardingPrivacyPageView(facts: PushOnboardingCatalog.privacyFacts)
        case .paywall:
            if state.isOwned {
                PushOnboardingOwnedView(message: state.ownedBody ?? "", rows: state.ownedRows)
            } else {
                PushOnboardingPaywallView(plans: state.planOptions, selectedPlan: state.selectedPlan,
                                          renewalText: state.renewalText, message: state.paywallMessage,
                                          isEnabled: !state.isBusy) { plan in
                    viewModel.selectPlan(plan)
                }
            }
        case .permission:
            PushOnboardingPermissionView(eyebrow: state.arrival?.eyebrow, isDenied: state.isPermissionDenied)
        case .configure:
            PushOnboardingConfigureView(
                items: state.setupItems,
                selection: state.selection,
                notificationsOff: state.notificationsOff,
                isEnabled: !state.isBusy,
                onToggleRepository: { viewModel.toggleRepository($0) },
                onToggleApp: { viewModel.toggleApp($0) },
                onToggleRevenue: { viewModel.toggleRevenue($0) },
                onRunsScope: { viewModel.setRunsScope($0) }
            )
        case .applying:
            PushOnboardingApplyingView(rows: state.taskRows, failedCount: state.isApplying ? 0 : state.failedCount)
        case .done:
            PushOnboardingDoneView(summary: state.doneSummary)
        }
    }

    // MARK: - Buttons

    private func buildActionBar() -> some View {
        VStack(spacing: 0) {
            StackFlowActionBar(
                primaryTitle: state.primaryTitle,
                isPrimaryEnabled: state.isPrimaryEnabled,
                isPrimaryBusy: state.isPrimaryBusy,
                primaryIdentifier: "pushOnboarding.primary",
                primaryTint: state.isPrimaryPurple ? .pushOnboardingPurple : .accentColor,
                primary: { Task { await viewModel.primary() } },
                secondaryTitle: state.secondaryTitle,
                isSecondaryEnabled: state.isSecondaryEnabled,
                secondaryIdentifier: "pushOnboarding.secondary",
                secondary: { Task { await viewModel.secondary() } }
            )
            if state.showsPaywallLinks {
                PushOnboardingPaywallLinks(isEnabled: !state.isBusy,
                                           onRedeem: { Task { await viewModel.redeemCode() } },
                                           onRestore: { Task { await viewModel.restorePurchases() } })
            }
        }
    }
}

// MARK: - Colors

extension Color {
    /// StackConnect Push's purple (prototype `#7A2FE0`): eyebrows, dots,
    /// the paywall's button and the selected plan.
    static let pushOnboardingPurple = Color(red: 122 / 255, green: 47 / 255, blue: 224 / 255)
    /// The green eyebrows ("SUBSCRIBED", "ALREADY SUBSCRIBED"): prototype
    /// `#1F7A3D`, lighter in Dark Mode.
    static let pushOnboardingGreen = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 48 / 255, green: 209 / 255, blue: 88 / 255, alpha: 1)
            : UIColor(red: 31 / 255, green: 122 / 255, blue: 61 / 255, alpha: 1)
    })
}
