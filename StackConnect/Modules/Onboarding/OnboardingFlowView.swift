import SwiftUI

// MARK: - Factory

/// The first-launch onboarding (plan: prototype `onb/Main.dc.html`):
/// welcome, profile (Home preset), connect loops, then Projects. Presented
/// full screen by `StackConnectApp`; `onFinish` marks it done and closes it.
@MainActor
struct OnboardingFlowViewFactory {
    static func build(onFinish: @escaping () -> Void) -> some View {
        OnboardingFlowEntry(onFinish: onFinish)
    }
}

// MARK: - Entry

private struct OnboardingFlowEntry: View {
    @StateObject private var coordinator: OnboardingFlowCoordinator
    @StateObject private var viewModel = OnboardingFlowViewModel(
        firebaseProjects: LiveStackProjectFirebaseLoader(),
        firebaseApps: LiveProjectSuggestionFirebaseAppsLoader()
    )

    init(onFinish: @escaping () -> Void) {
        _coordinator = StateObject(wrappedValue: OnboardingFlowCoordinator(onFinish: onFinish))
    }

    var body: some View {
        OnboardingFlowView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct OnboardingFlowView<ViewModel: OnboardingFlowViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: OnboardingFlowCoordinator

    private var state: OnboardingFlowUiState { viewModel.uiState }

    var body: some View {
        VStack(spacing: 0) {
            buildTopBar()
            ScrollView {
                buildStep()
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .id(state.step)
            buildActionBar()
                .frame(maxWidth: 600)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .environment(\.analyticsScreen, state.step.analyticsScreen)
        .task { await viewModel.start() }
        .fullScreenCover(item: $coordinator.wizardEntry, onDismiss: {
            Task { await viewModel.wizardDidClose() }
        }, content: { entry in
            AccountWizardViewFactory.build(entry: entry) {
                coordinator.dismissWizard()
            }
        })
        .onChange(of: state.completion) { _, completion in
            if completion != nil { coordinator.finish() }
        }
    }

    // MARK: - Top bar

    private func buildTopBar() -> some View {
        HStack {
            Group {
                if state.canGoBack {
                    Button {
                        withAnimation { viewModel.back() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.backward")
                                .fontWeight(.semibold)
                            Text(OnboardingFlowCopy.back)
                        }
                    }
                    .accessibilityIdentifier("onboarding.back")
                }
            }
            .frame(minWidth: 80, alignment: .leading)

            Spacer(minLength: 8)

            if let position = state.progressPosition {
                StackStepProgressBar(current: position, total: state.progressSteps.count,
                                     accessibilityText: OnboardingFlowCopy.progressLabel(step: position, of: state.progressSteps.count))
            }

            Spacer(minLength: 8)

            Group {
                if state.canSkip {
                    Button(OnboardingFlowCopy.skip) {
                        Task { await viewModel.skip() }
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("onboarding.skip")
                }
            }
            .frame(minWidth: 80, alignment: .trailing)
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
        case .welcome(let page):
            OnboardingWelcomePageView(page: page, serviceNames: serviceNames, codeHostNames: codeHostNames)
        case .profile:
            OnboardingProfileStepView(selection: state.profile) { profile in
                viewModel.selectProfile(profile)
            }
        case .connect(let category):
            OnboardingConnectStepView(
                category: category,
                eyebrow: connectEyebrow(category),
                accounts: state.accountRows(for: category),
                providers: state.providers(for: category),
                onConnect: { provider in
                    guard !state.isBusy else { return }
                    coordinator.presentWizard(viewModel.connect(provider))
                },
                onRetry: { viewModel.retrySync(accountId: $0) }
            )
        case .projectsIntro:
            OnboardingProjectsIntroView(hasAccounts: !state.accounts.isEmpty, hasGooglePlay: state.isGooglePlayEnabled)
        case .projectSuggestions:
            OnboardingProjectSuggestionsView(suggestions: state.suggestions) { suggestion in
                viewModel.pickSuggestion(suggestion)
            }
        case .projectName:
            OnboardingProjectNameView(
                name: $viewModel.uiState.draft.name,
                color: Binding(get: { viewModel.uiState.draft.color }, set: { viewModel.selectColor($0) })
            ) {
                Task { await viewModel.primary() }
            }
        case .projectItems:
            OnboardingProjectItemsView(
                suggested: state.suggestedRows,
                providers: state.providerSummaries,
                selection: Set(state.draft.items),
                reason: { state.reason(for: $0) },
                onToggle: { viewModel.toggleItem($0) },
                onOpenProvider: { kind in
                    withAnimation { viewModel.openItemsProvider(kind) }
                }
            )
        case .projectItemsProvider(let kind):
            OnboardingProjectProviderItemsView(
                kind: kind,
                companies: state.companies(for: kind),
                showsSearch: state.showsItemSearch(for: kind),
                query: $viewModel.uiState.itemSearchQuery,
                selection: Set(state.draft.items),
                reason: { state.reason(for: $0) },
                onToggle: { viewModel.toggleItem($0) },
                onToggleCompany: { viewModel.toggleCompany($0) }
            )
        case .projectReview:
            OnboardingProjectReviewView(draft: state.draft, sections: state.reviewSections, errorMessage: state.errorMessage)
        case .projectCreated:
            OnboardingProjectCreatedView(projects: state.createdProjects)
        }
    }

    // MARK: - Buttons

    private func buildActionBar() -> some View {
        StackFlowActionBar(
            primaryTitle: state.primaryTitle,
            isPrimaryEnabled: state.isPrimaryEnabled,
            isPrimaryBusy: state.isPrimaryBusy,
            primaryIdentifier: "onboarding.primary",
            primary: { Task { await viewModel.primary() } },
            secondaryTitle: state.secondaryTitle,
            isSecondaryEnabled: state.isSecondaryEnabled,
            secondaryIdentifier: "onboarding.secondary",
            secondary: { Task { await viewModel.secondary() } }
        ) {
            if case .welcome(let page) = state.step {
                StackPageDots(current: page, total: OnboardingStep.welcomePageCount,
                              accessibilityText: OnboardingFlowCopy.pageLabel(page, of: OnboardingStep.welcomePageCount))
                    .padding(.bottom, 8)
            }
        }
    }

    // MARK: - Copy

    /// The store and analytics services new accounts may be added to.
    private var serviceNames: [String] {
        (state.providers(for: .stores) + state.providers(for: .growth)).map(\.displayName)
    }

    private var codeHostNames: [String] {
        state.providers(for: .code).map(\.displayName)
    }

    private func connectEyebrow(_ category: AccountCategory) -> String {
        let position = state.progressPosition ?? 1
        return OnboardingFlowCopy.stepEyebrow(step: position, of: state.progressSteps.count,
                                              topic: OnboardingFlowCopy.categoryTopic(category))
    }
}
