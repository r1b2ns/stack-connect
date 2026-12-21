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
        firebaseApps: LiveProjectSuggestionFirebaseAppsLoader(),
        backupImport: BackupImportPresenter.shared,
        flagChanges: FeatureFlagsStore.shared.changes
    )

    init(onFinish: @escaping () -> Void) {
        _coordinator = StateObject(wrappedValue: OnboardingFlowCoordinator(onFinish: onFinish))
    }

    var body: some View {
        OnboardingFlowView(viewModel: viewModel)
            .environmentObject(coordinator)
            // "Restore from a backup", and backups received meanwhile.
            .backupImportOnboardingHost { report in
                Task { await viewModel.backupImportDidClose(report) }
            }
    }
}

// MARK: - View

struct OnboardingFlowView<ViewModel: OnboardingFlowViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: OnboardingFlowCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Background / return, for `onboarding_backgrounded` / `_resumed`.
    /// Observed here (also while the account wizard covers the onboarding)
    /// and forwarded: the view model stays free of SwiftUI.
    @Environment(\.scenePhase) private var scenePhase

    private var state: OnboardingFlowUiState { viewModel.uiState }

    var body: some View {
        Group {
            if state.step == .push {
                // Their own header (Back, four dots, no Skip) and buttons.
                PushOnboardingViewFactory.build(context: state.pushContext) { result in
                    viewModel.pushDidFinish(result)
                }
                .transition(.opacity)
            } else {
                buildSteps()
            }
        }
        .environment(\.analyticsScreen, state.step.analyticsScreen)
        .task { await viewModel.start() }
        .fullScreenCover(item: $coordinator.wizardEntry, onDismiss: {
            Task { await viewModel.wizardDidClose() }
        }, content: { entry in
            AccountWizardViewFactory.build(entry: entry, origin: .onboarding, source: .onboarding) {
                coordinator.dismissWizard()
            }
        })
        .onChange(of: state.completion) { _, completion in
            if completion != nil { coordinator.finish() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: viewModel.appDidEnterBackground()
            case .active:     viewModel.appDidBecomeActive()
            default:          break
            }
        }
    }

    private func buildSteps() -> some View {
        VStack(spacing: 0) {
            buildTopBar()
            if case .welcome(let page) = state.step {
                buildWelcomePager(page: page)
            } else {
                buildStepScroll {
                    buildStep()
                }
                .scrollDismissesKeyboard(.interactively)
                .id(state.step)
            }
            buildActionBar()
                .frame(maxWidth: 600)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    // MARK: - Top bar

    /// Back, the progress bar always centered on the screen, Skip.
    private func buildTopBar() -> some View {
        StackFlowTopBar {
            if state.canGoBack {
                Button {
                    withAnimation(reduceMotion ? nil : .default) { viewModel.back() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.backward")
                            .fontWeight(.semibold)
                        Text(OnboardingFlowCopy.back)
                    }
                }
                .accessibilityIdentifier("onboarding.back")
            }
        } center: {
            if let position = state.progressPosition {
                StackStepProgressBar(current: position, total: state.progressSteps.count,
                                     accessibilityText: OnboardingFlowCopy.progressLabel(step: position, of: state.progressSteps.count))
                    .accessibilityIdentifier("onboarding.progress")
            }
        } trailing: {
            if state.showsSkip {
                Button(OnboardingFlowCopy.skip) {
                    Task { await viewModel.skip() }
                }
                .foregroundStyle(.secondary)
                .disabled(!state.canSkip)
                .accessibilityIdentifier("onboarding.skip")
            }
        }
    }

    // MARK: - Steps

    /// A step's content in a vertical scroll, at most 600 pt wide.
    private func buildStepScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
        }
    }

    /// The welcome pages, the only steps paged by a horizontal swipe. The
    /// selection is the step's page: a swipe reports it to the view model,
    /// and Next / Back / Skip move it (animated unless Reduce Motion is on).
    private func buildWelcomePager(page: Int) -> some View {
        TabView(selection: Binding(
            get: { page },
            set: { viewModel.swipeToWelcomePage($0) }
        )) {
            ForEach(1...OnboardingStep.welcomePageCount, id: \.self) { index in
                buildStepScroll {
                    OnboardingWelcomePageView(page: index, serviceNames: serviceNames, codeHostNames: codeHostNames)
                }
                .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .animation(reduceMotion ? nil : .default, value: page)
        .accessibilityIdentifier("onboarding.welcomePager")
    }

    @ViewBuilder
    private func buildStep() -> some View {
        switch state.step {
        case .welcome(let page):
            // Shown by `buildWelcomePager`; kept for an exhaustive switch.
            OnboardingWelcomePageView(page: page, serviceNames: serviceNames, codeHostNames: codeHostNames)
        case .profile:
            OnboardingProfileStepView(selection: state.profile) { profile in
                viewModel.selectProfile(profile)
            }
        case .connect(let category):
            OnboardingConnectStepView(
                category: category,
                eyebrow: connectEyebrow(category),
                importedAccounts: state.importedAccountRows(for: category),
                accounts: state.connectedAccountRows(for: category),
                providers: state.providers(for: category),
                onConnect: { provider in
                    guard !state.isBusy else { return }
                    coordinator.presentWizard(viewModel.connect(provider))
                },
                onRetry: { viewModel.retrySync(accountId: $0) }
            )
        case .projectsIntro:
            if state.showsImportedProjects {
                OnboardingRestoredProjectsView(projects: state.importedProjects)
            } else {
                OnboardingProjectsIntroView(hasAccounts: !state.accounts.isEmpty, hasGooglePlay: state.isGooglePlayEnabled)
            }
        case .projectSuggestions:
            OnboardingProjectSuggestionsView(suggestions: state.suggestions,
                                             showsTitle: state.showsSuggestionsTitle) { suggestion in
                viewModel.pickSuggestion(suggestion)
            }
        case .projectName:
            OnboardingProjectNameView(
                name: projectNameBinding,
                color: Binding(get: { viewModel.uiState.draft.color }, set: { viewModel.selectColor($0) })
            ) {
                Task { await viewModel.primary() }
            }
        case .projectItems:
            OnboardingProjectItemsView(
                suggested: state.suggestedRows,
                manual: state.manualSections,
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
            OnboardingProjectReviewView(name: projectNameBinding, description: $viewModel.uiState.draft.description,
                                        draft: state.draft, sections: state.reviewSections, errorMessage: state.errorMessage)
        case .projectCreated:
            OnboardingProjectCreatedView(projects: state.createdProjects)
        case .push:
            // Shown by `body` in place of the steps; kept for an exhaustive switch.
            EmptyView()
        case .appLock:
            OnboardingAppLockStepView(
                biometry: state.appLockBiometry,
                eyebrow: OnboardingFlowCopy.stepEyebrow(step: state.progressPosition ?? state.progressSteps.count,
                                                        of: state.progressSteps.count, topic: OnboardingFlowCopy.securityTopic),
                isEnabled: state.didEnableAppLock,
                message: state.appLockMessage
            )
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
            if state.showsSyncHint {
                StackSyncStatusLabel(status: .syncing, syncingTitle: OnboardingFlowCopy.waitingForSync,
                                     syncedTitle: "", failedTitle: "")
                    .accessibilityIdentifier("onboarding.syncHint")
            }
            if case .welcome(let page) = state.step {
                StackPageDots(current: page, total: OnboardingStep.welcomePageCount,
                              accessibilityText: OnboardingFlowCopy.pageLabel(page, of: OnboardingStep.welcomePageCount))
                    .padding(.bottom, 8)
            }
        }
    }

    /// The project name, capped by the view model as it is typed or pasted.
    private var projectNameBinding: Binding<String> {
        Binding(get: { viewModel.uiState.draft.name }, set: { viewModel.setProjectName($0) })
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
