import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol OnboardingFlowViewModelProtocol: ObservableObject {
    var uiState: OnboardingFlowUiState { get set }

    /// Reads the accounts and sends the first `screen_view`. Once.
    func start() async
    func primary() async
    func secondary() async
    func skip() async
    func back()
    /// A horizontal swipe settled on welcome page `page` (1-based). Only
    /// the welcome pages page this way; any other step ignores it.
    func swipeToWelcomePage(_ page: Int)

    func selectProfile(_ profile: OnboardingProfile)
    /// A provider of the current connect loop: the wizard entry to present.
    func connect(_ provider: ProviderType) -> AccountWizardEntry
    /// The account wizard closed (Cancel, or done).
    func wizardDidClose() async
    /// Runs a failed first sync again.
    func retrySync(accountId: String)

    func pickSuggestion(_ suggestion: ProjectSuggestion)
    /// The project name field (Name and Review): capped to
    /// `StackProject.maxNameLength` (typing stops there, a paste is cut).
    func setProjectName(_ name: String)
    func toggleItem(_ item: StackProjectItem)
    /// A store (or Code) row of Link Items: its items, by company.
    func openItemsProvider(_ kind: AccountProviderGroup.Kind)
    /// Select all / Deselect all of a company on a store's items: checks
    /// every row shown, or unchecks them all when they are all checked.
    func toggleCompany(_ company: OnboardingProjectItemCompany)
    func selectColor(_ color: StackProjectColor)
    /// The StackConnect Push pages ended: on to the app lock, or the Home.
    func pushDidFinish(_ result: PushOnboardingResult)
}

// MARK: - UiState

struct OnboardingFlowUiState {
    var step: OnboardingStep = .welcome(1)
    var profile: OnboardingProfile?

    /// The connect loops offered, in order (a loop with no provider is left out).
    var connectSteps: [AccountCategory] = []
    var providersByCategory: [AccountCategory: [ProviderType]] = [:]
    /// Flag `projects`: the Projects intro and creation steps.
    var isProjectsEnabled = false
    /// New Google Play accounts may be added (flag `googlePlayAccounts`).
    var isGooglePlayEnabled = false

    /// Every stored account.
    var accounts: [AccountModel] = []
    /// Accounts connected here whose first sync is running.
    var syncingAccountIds: Set<String> = []
    /// Accounts connected here whose first sync failed.
    var failedSyncAccountIds: Set<String> = []
    /// The running first sync took longer than the lock allows: Continue
    /// and Skip work again (the rows still say "Syncing"), so a sync that
    /// never ends can't keep the user in the onboarding.
    var isSyncLockReleased = false
    /// The account wizard is open, or the accounts are read again after it
    /// closed: the buttons wait, so Continue can't race the reload.
    var isAwaitingWizard = false

    /// Project creation is reading the accounts' items.
    var isLoadingProjects = false
    var suggestions: [ProjectSuggestion] = []
    /// "Suggestions:" above the first suggestion card: only when there is one.
    var showsSuggestionsTitle: Bool { !suggestions.isEmpty }
    var itemSections: [OnboardingProjectItemSection] = []
    var draft = OnboardingProjectDraft()
    /// The search of a store's items (`projectItemsProvider`): name and
    /// identifier. Cleared each time a store is opened.
    var itemSearchQuery = ""
    var createdProjects: [OnboardingCreatedProject] = []
    var isCreatingProject = false
    var errorMessage: String?

    /// The app lock step is offered: the device has a passcode and the lock
    /// is still off (read once, at launch of the onboarding).
    var offersAppLock = false
    /// What the device unlocks with: the app lock step's icon and wording.
    var appLockBiometry: AppLockBiometry = .faceID
    /// The prompt that turns the app lock on is showing.
    var isEnablingAppLock = false
    /// The app lock was turned on here: the confirmation shows, then the Home.
    var didEnableAppLock = false
    /// The last prompt was cancelled or failed: "Try again, or Not now".
    var appLockMessage: String?
    /// How the onboarding ends once the push pages and the app lock step
    /// are left.
    var pendingCompletion: OnboardingCompletion?

    /// The push pages may show: iOS 17.2 or later (read once, at launch of
    /// the onboarding). Not behind a feature flag: always offered where
    /// supported, once at least one account is connected.
    var offersPush = false
    /// How the push pages ended; `nil` until they did (or when not shown).
    var pushResult: PushOnboardingResult?

    /// Set once the onboarding ended: the view closes it.
    var completion: OnboardingCompletion?

    // MARK: Derived

    /// The steps of the progress bar: the profile, the connect loops,
    /// Projects, then the app lock when it is offered.
    var progressSteps: [OnboardingStep] {
        [.profile] + connectSteps.map(OnboardingStep.connect) + (isProjectsEnabled ? [.projectsIntro] : [])
            + (showsPush ? [.push] : []) + (offersAppLock ? [.appLock] : [])
    }

    /// The push pages are offered and not done yet... or done: they stay in
    /// the progress once shown. Push needs something to alert about, so
    /// they are left out without an account.
    var showsPush: Bool { offersPush && (!accounts.isEmpty || pushResult != nil) }

    /// What the push pages are told: the profile, what the accounts cover
    /// and the last project created here.
    var pushContext: PushOnboardingContext {
        let project = createdProjects.last.map { PushOnboardingProject(name: $0.name, items: $0.items) }
        return PushOnboardingContext(profile: profile, connected: .from(accounts.map(\.providerType)), project: project)
    }

    /// 1-based position in `progressSteps`; `nil` on the welcome pages.
    var progressPosition: Int? {
        if step.isWelcome { return nil }
        let current = step.isProjectCreation ? OnboardingStep.projectsIntro : step
        return progressSteps.firstIndex(of: current).map { $0 + 1 }
    }

    /// Work is running that a step change would orphan: Back, Skip and the
    /// buttons wait for it.
    var isBusy: Bool { isLoadingProjects || isCreatingProject || isAwaitingWizard || isEnablingAppLock || didEnableAppLock }

    /// A first sync is still running: projects would miss its items.
    var isSyncingAccounts: Bool { !syncingAccountIds.isEmpty }

    /// A first sync is running and the step moves on: Continue, Skip and
    /// the secondary button wait for it (visible, disabled, with a hint).
    /// Not on the welcome pages (nothing is connected before them) nor the
    /// push pages (their own buttons; every way there passes a locked step,
    /// and syncs start only on a connect step). Back is never locked.
    var isWaitingForSync: Bool {
        isSyncingAccounts && !isSyncLockReleased && !step.isWelcome && step != .push && completion == nil
    }

    /// The "still syncing" hint above the buttons. Projects shows it in its
    /// primary button's title already.
    var showsSyncHint: Bool { isWaitingForSync && step != .projectsIntro }

    /// Skip is in the top bar (it may still be disabled, see `canSkip`).
    var showsSkip: Bool { step != .projectCreated && step != .push && !isBusy && completion == nil }
    /// Skip works: shown, and no first sync to wait for.
    var canSkip: Bool { showsSkip && !isWaitingForSync }
    var canGoBack: Bool { previousStep != nil && !isBusy && completion == nil }

    var previousStep: OnboardingStep? {
        switch step {
        case .welcome(let page):
            return page > 1 ? .welcome(page - 1) : nil
        case .profile:
            return .welcome(OnboardingStep.welcomePageCount)
        case .connect(let category):
            guard let index = connectSteps.firstIndex(of: category), index > 0 else { return .profile }
            return .connect(connectSteps[index - 1])
        case .projectsIntro:
            return connectSteps.last.map(OnboardingStep.connect) ?? .profile
        case .projectSuggestions:
            return .projectsIntro
        case .projectName:
            return suggestions.isEmpty ? .projectsIntro : .projectSuggestions
        case .projectItems:
            return .projectName
        case .projectItemsProvider:
            return .projectItems
        case .projectReview:
            return .projectItems
        case .projectCreated, .push, .appLock:
            return nil
        }
    }

    func providers(for category: AccountCategory) -> [ProviderType] {
        providersByCategory[category] ?? []
    }

    /// The stored accounts of `category`, by provider then name.
    func accountRows(for category: AccountCategory) -> [OnboardingAccountRow] {
        accounts
            .filter { $0.providerType.category == category }
            .sorted { lhs, rhs in
                let left = ProjectSuggestionEngine.sectionOrder(lhs.providerType)
                let right = ProjectSuggestionEngine.sectionOrder(rhs.providerType)
                if left != right { return left < right }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .map { account in
                let status: StackSyncStatusLabel.Status = syncingAccountIds.contains(account.id)
                    ? .syncing : (failedSyncAccountIds.contains(account.id) ? .failed : .synced)
                return OnboardingAccountRow(id: account.id, name: account.name, provider: account.providerType, syncStatus: status)
            }
    }

    var primaryTitle: String {
        switch step {
        case .welcome(let page):
            return page < OnboardingStep.welcomePageCount ? OnboardingFlowCopy.next : OnboardingFlowCopy.getStarted
        case .profile:
            return OnboardingFlowCopy.continueTitle
        case .connect(let category):
            return accountRows(for: category).isEmpty ? OnboardingFlowCopy.notNow : OnboardingFlowCopy.continueTitle
        case .projectsIntro:
            if accounts.isEmpty { return OnboardingFlowCopy.goToHome }
            return isSyncingAccounts ? OnboardingFlowCopy.syncingAccounts : OnboardingFlowCopy.createAProject
        case .projectSuggestions:
            return OnboardingFlowCopy.buildOneMyself
        case .projectName:
            return OnboardingFlowCopy.next
        case .projectItems:
            return draft.items.isEmpty ? OnboardingFlowCopy.pickAtLeastOneItem : OnboardingFlowCopy.nextWithCount(draft.items.count)
        case .projectItemsProvider:
            return OnboardingFlowCopy.doneTitle
        case .projectReview:
            return OnboardingFlowCopy.createProject
        case .projectCreated:
            return OnboardingFlowCopy.goToHome
        case .push:
            // The push pages show their own buttons.
            return OnboardingFlowCopy.continueTitle
        case .appLock:
            return OnboardingFlowCopy.turnOnAppLock(appLockBiometry)
        }
    }

    var isPrimaryEnabled: Bool {
        guard !isAwaitingWizard, completion == nil, !isWaitingForSync else { return false }
        switch step {
        case .profile:           return profile != nil
        case .projectName:       return !draft.trimmedName.isEmpty
        case .projectItems:      return !draft.items.isEmpty
        case .projectsIntro:     return !isLoadingProjects && (accounts.isEmpty || !isSyncingAccounts)
        case .projectReview:     return !isCreatingProject && !draft.trimmedName.isEmpty
        case .projectCreated:    return !isLoadingProjects
        case .appLock:           return !isEnablingAppLock && !didEnableAppLock
        case .push:              return false
        case .welcome, .connect, .projectSuggestions, .projectItemsProvider:
            return true
        }
    }

    /// The primary button shows a spinner.
    var isPrimaryBusy: Bool {
        (step == .projectsIntro && isLoadingProjects) || (step == .projectReview && isCreatingProject)
            || (step == .appLock && isEnablingAppLock)
    }

    /// The secondary button waits like the primary one.
    var isSecondaryEnabled: Bool { !isBusy && completion == nil && !isWaitingForSync }

    var secondaryTitle: String? {
        switch step {
        case .projectsIntro:  return accounts.isEmpty ? OnboardingFlowCopy.connectAnAccount : OnboardingFlowCopy.maybeLater
        case .projectCreated: return OnboardingFlowCopy.createAnotherProject
        case .appLock:        return OnboardingFlowCopy.notNow
        default:              return nil
        }
    }

    /// The sections of the Review step: only the checked items.
    var reviewSections: [OnboardingProjectItemSection] {
        let checked = Set(draft.items)
        return itemSections
            .map { OnboardingProjectItemSection(kind: $0.kind, rows: $0.rows.filter { checked.contains($0.item) }) }
            .filter { !$0.rows.isEmpty }
    }

    /// The reason chip of an item: only for the items of the suggestion the
    /// project started from.
    func reason(for item: StackProjectItem) -> ProjectSuggestionReason? {
        draft.suggestion?.reason(for: item)
    }

    // MARK: Link Items

    /// A store's items get a search field past this many items.
    static let itemSearchThreshold = 8

    /// The rows of Link Items: one per store (or Code) with items, in the
    /// accounts lists' order, with how many of its items are checked.
    var providerSummaries: [OnboardingProjectProviderSummary] {
        let checked = Set(draft.items)
        return itemSections.map { section in
            OnboardingProjectProviderSummary(kind: section.kind, itemCount: section.rows.count,
                                             selectedCount: section.rows.filter { checked.contains($0.item) }.count)
        }
    }

    /// The items of the suggestion the project started from, above the store
    /// rows so the common case needs no drill-down. Empty from scratch.
    var suggestedRows: [OnboardingProjectItemRow] {
        guard let suggestion = draft.suggestion else { return [] }
        let rows = Dictionary(itemSections.flatMap(\.rows).map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        return suggestion.items.compactMap { rows[$0] }
    }

    /// "Added by you": the checked items not in Suggested (all of them from
    /// scratch), in the order they were checked, one section per store (or
    /// Code) in the accounts lists' order. Empty when nothing was added.
    var manualSections: [OnboardingProjectItemSection] {
        let suggested = Set(suggestedRows.map(\.item))
        var kindOrder: [AccountProviderGroup.Kind] = []
        var rowsByKind: [AccountProviderGroup.Kind: [OnboardingProjectItemRow]] = [:]
        var rowByItem: [StackProjectItem: (kind: AccountProviderGroup.Kind, row: OnboardingProjectItemRow)] = [:]
        for section in itemSections {
            kindOrder.append(section.kind)
            for row in section.rows where rowByItem[row.item] == nil {
                rowByItem[row.item] = (section.kind, row)
            }
        }
        for item in draft.items where !suggested.contains(item) {
            guard let entry = rowByItem[item] else { continue }
            rowsByKind[entry.kind, default: []].append(entry.row)
        }
        return kindOrder.compactMap { kind in
            rowsByKind[kind].map { OnboardingProjectItemSection(kind: kind, rows: $0) }
        }
    }

    /// The `section` of an item toggle: where the row was.
    func itemToggleSection(for item: StackProjectItem) -> String {
        if case .projectItemsProvider = step { return "provider" }
        return suggestedRows.contains { $0.item == item } ? "suggested" : "manual"
    }

    /// How many items a store holds (search ignored).
    func itemCount(for kind: AccountProviderGroup.Kind) -> Int {
        itemSections.first { $0.kind == kind }?.rows.count ?? 0
    }

    /// A store with many items gets a search field.
    func showsItemSearch(for kind: AccountProviderGroup.Kind) -> Bool {
        itemCount(for: kind) > Self.itemSearchThreshold
    }

    /// A store's items matching `itemSearchQuery`, by company (by name);
    /// each company's items keep Link Items' order (by name).
    func companies(for kind: AccountProviderGroup.Kind) -> [OnboardingProjectItemCompany] {
        let rows = (itemSections.first { $0.kind == kind }?.rows ?? []).filter { $0.matches(itemSearchQuery) }
        var order: [String] = []
        var grouped: [String: [OnboardingProjectItemRow]] = [:]
        for row in rows {
            let key = row.company.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(row)
        }
        return order
            .compactMap { key in
                grouped[key].flatMap { rows in rows.first.map { OnboardingProjectItemCompany(id: key, name: $0.company, rows: rows) } }
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Sync

/// The first sync of the accounts just connected, for "Syncing → Synced".
@MainActor
protocol OnboardingAccountSyncing {
    /// Returns once a sync that started after the call has finished:
    /// `true` when it synced every account.
    func syncNewAccounts() async -> Bool
}

@MainActor
struct LiveOnboardingAccountSync: OnboardingAccountSyncing {
    func syncNewAccounts() async -> Bool {
        let service = SyncService.shared
        await service.requestFollowUpSync(mode: .full, trigger: .foreground, screen: .onboardingConnect).value
        return service.state.lastError == nil && service.state.lastRunFailedAccountCount == 0
    }
}

// MARK: - Implementation

@MainActor
final class OnboardingFlowViewModel: OnboardingFlowViewModelProtocol {

    @Published var uiState = OnboardingFlowUiState()

    private let storage: PersistentStorable
    private let preferences: KeyStorable
    private let homePreset: OnboardingHomePresetApplying
    private let analytics: AnalyticsTracking
    private let userProperties: AnalyticsUserPropertySetting?
    private let accountSync: OnboardingAccountSyncing
    private let projectStore: StackProjectStoring
    private let inventoryLoader: StackProjectInventoryLoading
    private let firebaseProjects: StackProjectFirebaseLoading?
    private let firebaseApps: ProjectSuggestionFirebaseAppsLoading?
    private let now: () -> Date
    private let appLock: AppLockSwitch
    /// How long "App lock is on" shows before the Home.
    private let appLockConfirmationDelay: Duration
    /// How long a first sync may lock Continue and Skip.
    private let syncLockTimeout: Duration
    /// Releases the sync lock once `syncLockTimeout` passed.
    private var syncLockTask: Task<Void, Never>?

    private var hasStarted = false
    /// The connect loop whose provider opened the wizard, and the accounts
    /// stored at that moment (a new one is what the wizard added).
    private var pendingConnection: (provider: ProviderType, category: AccountCategory, knownAccountIds: Set<String>)?
    /// The bundle IDs registered in each Firebase project (a network read),
    /// kept between project creations. Never an empty result; dropped when
    /// the accounts change or a first sync finishes.
    private var firebaseIdentifiersCache: [StackProjectItem: [String]]?
    /// Whether the Home had no layout and no account when the onboarding
    /// started: only then does the profile's preset replace the Home's widgets.
    private var canApplyPreset = true

    /// The first syncs running, exposed so tests can await them.
    private(set) var syncTasks: [Task<Void, Never>] = []

    init(
        storage: PersistentStorable? = nil,
        preferences: KeyStorable = UserDefaultsStorable(),
        homePreset: OnboardingHomePresetApplying? = nil,
        featureFlags: FeatureFlags = .shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        userProperties: AnalyticsUserPropertySetting? = AnalyticsService.shared,
        accountSync: OnboardingAccountSyncing = LiveOnboardingAccountSync(),
        projectStore: StackProjectStoring? = nil,
        inventoryLoader: StackProjectInventoryLoading? = nil,
        firebaseProjects: StackProjectFirebaseLoading? = nil,
        firebaseApps: ProjectSuggestionFirebaseAppsLoading? = nil,
        appLock: AppLockSwitch? = nil,
        isPushOnboardingSupported: Bool = PushOnboardingAvailability.isSupportedOS,
        appLockConfirmationDelay: Duration = .milliseconds(1200),
        syncLockTimeout: Duration = .seconds(90),
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.preferences = preferences
        self.homePreset = homePreset ?? OnboardingHomePreset(preferences: preferences)
        self.analytics = analytics
        self.userProperties = userProperties
        self.accountSync = accountSync
        self.projectStore = projectStore ?? StackProjectStore.store(for: storage)
        self.inventoryLoader = inventoryLoader ?? StackProjectInventoryLoader(storage: storage)
        self.firebaseProjects = firebaseProjects
        self.firebaseApps = firebaseApps
        self.now = now
        let appLock = appLock ?? AppLockSwitch.live()
        self.appLock = appLock
        self.appLockConfirmationDelay = appLockConfirmationDelay
        self.syncLockTimeout = syncLockTimeout

        var providers: [AccountCategory: [ProviderType]] = [:]
        for category in OnboardingStep.connectOrder {
            providers[category] = OnboardingConnectCatalog.providers(for: category, featureFlags: featureFlags)
        }
        uiState.providersByCategory = providers
        uiState.connectSteps = OnboardingStep.connectOrder.filter { !(providers[$0] ?? []).isEmpty }
        uiState.isProjectsEnabled = featureFlags.isEnabled(.projects)
        uiState.isGooglePlayEnabled = featureFlags.canAddAccounts(of: .googlePlay)
        // Left out when the lock is already on, or the device has no
        // passcode (nothing could unlock it).
        uiState.offersAppLock = !appLock.isEnabled && appLock.isAvailable
        uiState.appLockBiometry = appLock.biometry
        uiState.offersPush = isPushOnboardingSupported
    }

    // MARK: Start

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await reloadAccounts()
        // An existing layout or existing accounts (an interrupted onboarding,
        // an install whose `hasSeenWelcome` was lost) keep the user's Home.
        // Delete All Accounts wipes both, so a reset still gets the preset.
        canApplyPreset = uiState.accounts.isEmpty && preferences.data(forKey: HomeViewModel.widgetsStorageKey) == nil
        trackScreen(uiState.step)
        Log.print.info("[Onboarding] Started")
    }

    // MARK: Buttons

    func primary() async {
        let step = uiState.step
        guard uiState.isPrimaryEnabled else { return }
        switch step {
        case .welcome(let page):
            tap(.onboardingNext, [AnalyticsParameterKey.page: .int(page)])
            go(page < OnboardingStep.welcomePageCount ? .welcome(page + 1) : .profile)

        case .profile:
            guard let profile = uiState.profile else { return }
            tap(.onboardingContinue, [AnalyticsParameterKey.kind: .string(profile.rawValue)])
            applyPreset(profile: profile, kindValue: profile.rawValue)
            leaveProfile()

        case .connect(let category):
            tap(.onboardingContinue, [
                AnalyticsParameterKey.category: .string(category.rawValue),
                AnalyticsParameterKey.count: .int(uiState.accountRows(for: category).count)
            ])
            leaveConnect(category)

        case .projectsIntro:
            if uiState.accounts.isEmpty {
                tap(.onboardingGoHome)
                finish(.noAccounts)
            } else {
                tap(.onboardingCreateProject, [AnalyticsParameterKey.count: .int(uiState.createdProjects.count)])
                await startProjectCreation()
            }

        case .projectSuggestions:
            tap(.onboardingProjectScratch)
            uiState.draft = freshDraft()
            go(.projectName)

        case .projectName:
            guard !uiState.draft.trimmedName.isEmpty else { return }
            tap(.onboardingContinue, [
                AnalyticsParameterKey.step: .string("name"),
                AnalyticsParameterKey.fromSuggestion: .bool(uiState.draft.suggestion != nil)
            ])
            go(.projectItems)

        case .projectItems:
            guard !uiState.draft.items.isEmpty else { return }
            tap(.onboardingContinue, [
                AnalyticsParameterKey.step: .string("items"),
                AnalyticsParameterKey.count: .int(uiState.draft.items.count)
            ])
            uiState.draft.reviewNameBaseline = uiState.draft.trimmedName
            go(.projectReview)

        case .projectItemsProvider(let kind):
            let selected = uiState.providerSummaries.first { $0.kind == kind }?.selectedCount ?? 0
            tap(.onboardingContinue, [
                AnalyticsParameterKey.step: .string("items_provider"),
                AnalyticsParameterKey.kind: .string(kind.onboardingAnalyticsValue),
                AnalyticsParameterKey.count: .int(selected)
            ])
            go(.projectItems)

        case .projectReview:
            await createProject()

        case .projectCreated:
            tap(.onboardingGoHome, [AnalyticsParameterKey.projectCount: .int(uiState.createdProjects.count)])
            finish(.finished)

        case .push:
            break
        case .appLock:
            await enableAppLock()
        }
    }

    func secondary() async {
        guard uiState.isSecondaryEnabled else { return }
        switch uiState.step {
        case .projectsIntro:
            if uiState.accounts.isEmpty {
                tap(.onboardingConnectFirst)
                go(uiState.connectSteps.first.map(OnboardingStep.connect) ?? .profile)
            } else {
                tap(.onboardingProjectsLater)
                finish(.finished)
            }
        case .projectCreated:
            tap(.onboardingProjectAnother, [AnalyticsParameterKey.projectCount: .int(uiState.createdProjects.count)])
            await startProjectCreation()
        case .appLock:
            tap(.onboardingAppLockLater, [AnalyticsParameterKey.kind: .string(uiState.appLockBiometry.analyticsValue)])
            finish(uiState.pendingCompletion ?? .finished)
        default:
            break
        }
    }

    func skip() async {
        let step = uiState.step
        guard uiState.canSkip else { return }
        tap(.onboardingSkip, [AnalyticsParameterKey.scope: .string(step.skipScope)])
        switch step {
        case .welcome:
            go(.profile)
        case .profile:
            // Skip = the Other preset, reported as `kind=none`, unless a
            // profile was already picked.
            applyPreset(profile: uiState.profile ?? .other, kindValue: uiState.profile?.rawValue ?? "none")
            leaveProfile()
        case .connect(let category):
            leaveConnect(category)
        case .projectsIntro, .projectSuggestions, .projectName, .projectItems, .projectItemsProvider, .projectReview:
            finish(uiState.createdProjects.isEmpty ? .skippedProjects : .finished)
        case .appLock:
            finish(uiState.pendingCompletion ?? .finished)
        case .projectCreated, .push:
            break
        }
    }

    func back() {
        guard uiState.canGoBack, let previous = uiState.previousStep else { return }
        if uiState.step == .projectReview, uiState.draft.isNameEditedInReview {
            uiState.draft.wasNameEditedInReview = true
        }
        tap(.onboardingBack)
        go(previous)
    }

    func swipeToWelcomePage(_ page: Int) {
        guard case .welcome(let current) = uiState.step,
              (1...OnboardingStep.welcomePageCount).contains(page),
              page != current,
              !uiState.isBusy, uiState.completion == nil else { return }
        // No `onboarding_next` / `onboarding_back`: no button was tapped.
        // The page's `screen_view` says it was reached by a swipe.
        uiState.errorMessage = nil
        uiState.step = .welcome(page)
        trackScreen(uiState.step, source: OnboardingStep.swipeSource)
    }

    // MARK: Profile

    func selectProfile(_ profile: OnboardingProfile) {
        tap(.onboardingProfile, [AnalyticsParameterKey.kind: .string(profile.rawValue)])
        uiState.profile = profile
    }

    private func applyPreset(profile: OnboardingProfile, kindValue: String) {
        if canApplyPreset {
            homePreset.apply(profile.homeWidgets)
        } else {
            Log.print.info("[Onboarding] The Home already has a layout or accounts: preset not applied")
        }
        analytics.track(.action(.onboardingHomePreset, on: .onboardingProfile, parameters: [
            AnalyticsParameterKey.kind: .string(kindValue),
            AnalyticsParameterKey.count: .int(profile.homeWidgets.count),
            AnalyticsParameterKey.applied: .bool(canApplyPreset)
        ]))
        if let chosen = uiState.profile {
            preferences.set(chosen.rawValue, forKey: OnboardingProfile.storageKey)
            userProperties?.setUserProperties([.userProfile: chosen.rawValue])
        }
    }

    private func leaveProfile() {
        if let first = uiState.connectSteps.first {
            go(.connect(first))
        } else {
            leaveConnectLoops()
        }
    }

    // MARK: Connect

    func connect(_ provider: ProviderType) -> AccountWizardEntry {
        let category = provider.category
        pendingConnection = (provider, category, Set(uiState.accounts.map(\.id)))
        uiState.isAwaitingWizard = true
        tap(.onboardingConnectProvider, [
            AnalyticsParameterKey.kind: .string(provider.onboardingAnalyticsValue),
            AnalyticsParameterKey.category: .string(category.rawValue)
        ])
        analytics.track(.screenView(.accountWizard, parameters: [
            AnalyticsParameterKey.kind: .string(provider.onboardingAnalyticsValue),
            AnalyticsParameterKey.source: .string("onboarding")
        ]))
        Log.print.info("[Onboarding] Opening the account wizard for \(provider.rawValue, privacy: .public)")
        return .kind(.provider(provider))
    }

    func wizardDidClose() async {
        guard let pending = pendingConnection else {
            uiState.isAwaitingWizard = false
            return
        }
        pendingConnection = nil
        let didReload = await reloadAccounts()
        uiState.isAwaitingWizard = false
        guard uiState.completion == nil else { return }
        // Unknown outcome: neither a connection nor a cancel.
        guard didReload else { return }

        let added = uiState.accounts.filter { !pending.knownAccountIds.contains($0.id) }
        guard !added.isEmpty else {
            analytics.track(.buttonTap(.onboardingWizardCancel, on: .onboardingConnect, parameters: [
                AnalyticsParameterKey.kind: .string(pending.provider.onboardingAnalyticsValue)
            ]))
            return
        }

        // `count`: the n-th account of its provider.
        var counts: [ProviderType: Int] = [:]
        for account in uiState.accounts where pending.knownAccountIds.contains(account.id) {
            counts[account.providerType, default: 0] += 1
        }
        for account in added {
            counts[account.providerType, default: 0] += 1
            analytics.track(.action(.onboardingAccountConnected, on: .onboardingConnect, result: .success, parameters: [
                AnalyticsParameterKey.kind: .string(account.providerType.onboardingAnalyticsValue),
                AnalyticsParameterKey.category: .string(account.providerType.category.rawValue),
                AnalyticsParameterKey.count: .int(counts[account.providerType] ?? 1)
            ]))
        }
        Log.print.info("[Onboarding] \(added.count) account(s) connected")
        firebaseIdentifiersCache = nil
        trackScreen(uiState.step, returning: true)
        startFirstSync(of: added)
    }

    func retrySync(accountId: String) {
        guard uiState.failedSyncAccountIds.contains(accountId),
              let account = uiState.accounts.first(where: { $0.id == accountId }) else { return }
        startFirstSync(of: [account])
    }

    private func startFirstSync(of accounts: [AccountModel]) {
        let ids = accounts.map(\.id)
        uiState.syncingAccountIds.formUnion(ids)
        uiState.failedSyncAccountIds.subtract(ids)
        startSyncLock()
        let started = now()
        let task = Task { [weak self] in
            guard let self else { return }
            let succeeded = await self.accountSync.syncNewAccounts()
            let bucket = AnalyticsDurationBucket(seconds: self.now().timeIntervalSince(started))
            // The sync wrote new apps and repositories: read them again.
            self.firebaseIdentifiersCache = nil
            for account in accounts {
                self.uiState.syncingAccountIds.remove(account.id)
                if !succeeded { self.uiState.failedSyncAccountIds.insert(account.id) }
                // Nothing is reported once the onboarding ended.
                guard self.uiState.completion == nil else { continue }
                self.analytics.track(.action(.onboardingAccountSynced, on: .onboardingConnect, result: succeeded ? .success : .failure, parameters: [
                    AnalyticsParameterKey.kind: .string(account.providerType.onboardingAnalyticsValue),
                    AnalyticsParameterKey.durationBucket: .string(bucket.rawValue)
                ]))
            }
        }
        syncTasks.append(task)
    }

    /// Continue and Skip wait for the first sync, at most `syncLockTimeout`
    /// from its (latest) start.
    private func startSyncLock() {
        uiState.isSyncLockReleased = false
        syncLockTask?.cancel()
        let timeout = syncLockTimeout
        syncLockTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, self.uiState.isSyncingAccounts else { return }
            Log.print.notice("[Onboarding] First sync still running after the lock timeout: Continue and Skip work again")
            self.uiState.isSyncLockReleased = true
        }
    }

    private func leaveConnect(_ category: AccountCategory) {
        if let index = uiState.connectSteps.firstIndex(of: category), index + 1 < uiState.connectSteps.count {
            go(.connect(uiState.connectSteps[index + 1]))
        } else {
            leaveConnectLoops()
        }
    }

    /// After the last connect loop: Projects, or the Home when flag
    /// `projects` is OFF.
    private func leaveConnectLoops() {
        if uiState.isProjectsEnabled {
            go(.projectsIntro)
        } else {
            finish(uiState.accounts.isEmpty ? .noAccounts : .finished)
        }
    }

    // MARK: Projects

    func pickSuggestion(_ suggestion: ProjectSuggestion) {
        tap(.onboardingProjectSuggestion, [AnalyticsParameterKey.count: .int(suggestion.members.count)])
        var draft = freshDraft()
        draft.name = StackProject.cappedName(suggestion.name)
        draft.items = suggestion.preselectedItems
        draft.suggestion = suggestion
        uiState.draft = draft
        go(.projectName)
    }

    func setProjectName(_ name: String) {
        uiState.draft.name = StackProject.cappedName(name)
    }

    func toggleItem(_ item: StackProjectItem) {
        let isChecked = uiState.draft.items.contains(item)
        tap(.onboardingProjectItem, [
            AnalyticsParameterKey.kind: .string(item.provider?.onboardingAnalyticsValue ?? "unknown"),
            AnalyticsParameterKey.selected: .bool(!isChecked),
            AnalyticsParameterKey.suggested: .bool(uiState.reason(for: item) != nil),
            AnalyticsParameterKey.section: .string(uiState.itemToggleSection(for: item))
        ])
        if isChecked {
            uiState.draft.items.removeAll { $0 == item }
        } else {
            uiState.draft.items.append(item)
        }
    }

    func openItemsProvider(_ kind: AccountProviderGroup.Kind) {
        guard uiState.step == .projectItems, !uiState.isBusy else { return }
        tap(.onboardingProjectProvider, [
            AnalyticsParameterKey.kind: .string(kind.onboardingAnalyticsValue),
            AnalyticsParameterKey.count: .int(uiState.itemCount(for: kind))
        ])
        uiState.itemSearchQuery = ""
        go(.projectItemsProvider(kind))
    }

    func toggleCompany(_ company: OnboardingProjectItemCompany) {
        guard case .projectItemsProvider(let kind) = uiState.step, !company.rows.isEmpty else { return }
        let select = !company.isFullySelected(Set(uiState.draft.items))
        tap(.onboardingProjectSelectAll, [
            AnalyticsParameterKey.kind: .string(kind.onboardingAnalyticsValue),
            AnalyticsParameterKey.selected: .bool(select)
        ])
        let items = company.rows.map(\.item)
        if select {
            // Appended in the company's order: the draft keeps check order.
            let checked = Set(uiState.draft.items)
            uiState.draft.items.append(contentsOf: items.filter { !checked.contains($0) })
        } else {
            let removed = Set(items)
            uiState.draft.items.removeAll { removed.contains($0) }
        }
    }

    func selectColor(_ color: StackProjectColor) {
        uiState.draft.color = color
    }

    /// Reads the items fresh (after any first sync still running), then
    /// offers the suggestions (minus the items already in a project), or the
    /// name step when nothing matches. Nothing moves if the user left the
    /// step or the onboarding ended meanwhile.
    private func startProjectCreation() async {
        let origin = uiState.step
        uiState.errorMessage = nil
        uiState.isLoadingProjects = true
        defer { uiState.isLoadingProjects = false }
        // Normally done already: Create a project waits for the first syncs.
        for task in syncTasks { await task.value }
        let candidates = await loadProjectCandidates()
        let used: Set<StackProjectItem>
        do {
            used = Set(try await projectStore.projects().flatMap(\.items))
        } catch {
            Log.print.error("[Onboarding] Failed to read the projects: \(error.localizedDescription, privacy: .public)")
            used = []
        }
        guard uiState.step == origin, uiState.completion == nil else { return }
        uiState.suggestions = ProjectSuggestionEngine.suggestions(from: candidates, excluding: used)
        uiState.draft = freshDraft()
        go(uiState.suggestions.isEmpty ? .projectName : .projectSuggestions)
    }

    /// The inventory is read every time (local, cheap); only the Firebase
    /// registered apps (network) are cached, see `firebaseIdentifiersCache`.
    private func loadProjectCandidates() async -> [ProjectSuggestionCandidate] {
        var inventory = await inventoryLoader.load()
        // A Firebase account whose project list was never opened: its
        // projects are read live, as the item picker does.
        if let firebaseProjects {
            for account in inventory.accounts where account.providerType == .firebase && (inventory.firebaseProjects[account.id] ?? []).isEmpty {
                do {
                    inventory.setFirebaseProjects(try await firebaseProjects.projects(of: account), accountId: account.id)
                } catch {
                    Log.print.error("[Onboarding] Failed to load Firebase projects: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        let firebaseItems = inventory.accounts
            .filter { $0.providerType == .firebase }
            .flatMap { inventory.candidates(of: $0).map(\.item) }
        let identifiers: [StackProjectItem: [String]]
        if let cached = firebaseIdentifiersCache, Set(firebaseItems).isSubset(of: Set(cached.keys)) {
            identifiers = cached
        } else {
            identifiers = await firebaseApps?.identifiers(of: firebaseItems, accounts: inventory.accounts) ?? [:]
            firebaseIdentifiersCache = identifiers.isEmpty ? nil : identifiers
        }
        let candidates = ProjectSuggestionEngine.candidates(from: inventory, firebaseIdentifiers: identifiers)
        uiState.itemSections = Self.itemSections(of: inventory)
        return candidates
    }

    /// Every linkable item, grouped App Store Connect, Google Play, Firebase, Code.
    static func itemSections(of inventory: StackProjectInventory) -> [OnboardingProjectItemSection] {
        let rows = inventory.candidateSections().flatMap { section in
            section.candidates.map { candidate in
                let detail = candidate.detail.flatMap { $0.isEmpty || $0 == candidate.title ? nil : $0 }
                let subtitle = ([section.account.name] + (detail.map { [$0] } ?? [])).joined(separator: " · ")
                return OnboardingProjectItemRow(item: candidate.item, provider: section.account.providerType, title: candidate.title,
                                                subtitle: subtitle, detail: detail,
                                                company: company(of: candidate.item, account: section.account),
                                                iconURL: candidate.iconURL)
            }
        }
        return Dictionary(grouping: rows) { AccountProviderGroup.Kind(provider: $0.provider) }
            .sorted { $0.key.displayOrder < $1.key.displayOrder }
            .map { kind, rows in
                OnboardingProjectItemSection(kind: kind, rows: rows.sorted { lhs, rhs in
                    let left = ProjectSuggestionEngine.sectionOrder(lhs.provider)
                    let right = ProjectSuggestionEngine.sectionOrder(rhs.provider)
                    if left != right { return left < right }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                })
            }
    }

    /// The company an item comes from: a repository's owner, group or
    /// organization (the first component of its path), otherwise its
    /// account (App Store Connect team, Google Play developer account,
    /// Firebase account).
    static func company(of item: StackProjectItem, account: AccountModel) -> String {
        if case .repository(_, _, let path) = item {
            let components = path.split(separator: "/", omittingEmptySubsequences: true)
            if components.count > 1, let owner = components.first {
                return String(owner)
            }
        }
        return account.name
    }

    private func createProject() async {
        let draft = uiState.draft
        guard !draft.items.isEmpty, !draft.trimmedName.isEmpty, !uiState.isCreatingProject else { return }
        tap(.onboardingProjectCreate)
        uiState.isCreatingProject = true
        uiState.errorMessage = nil
        defer { uiState.isCreatingProject = false }
        do {
            let project = try await projectStore.create(name: draft.trimmedName, description: draft.description,
                                                        color: draft.color, items: draft.items)
            // Back and Skip are disabled meanwhile; this only guards the impossible.
            guard uiState.step == .projectReview, uiState.completion == nil else { return }
            let sectionCount = Set(draft.items.compactMap { $0.provider.map(AccountProviderGroup.Kind.init(provider:)) }).count
            let suggestedKept = draft.suggestion.map { suggestion in draft.items.filter { suggestion.items.contains($0) }.count } ?? 0
            analytics.track(.action(.onboardingProjectCreated, on: .onboardingProjectReview, result: .success, parameters: [
                AnalyticsParameterKey.count: .int(draft.items.count),
                AnalyticsParameterKey.sectionCount: .int(sectionCount),
                AnalyticsParameterKey.fromSuggestion: .bool(draft.suggestion != nil),
                AnalyticsParameterKey.suggestedKept: .int(suggestedKept),
                AnalyticsParameterKey.hasDescription: .bool(project.description != nil),
                AnalyticsParameterKey.nameEditedInReview: .bool(draft.isNameEditedInReview)
            ]))
            uiState.createdProjects.append(OnboardingCreatedProject(id: project.id, name: project.name, color: draft.color,
                                                                    itemCount: project.items.count, items: project.items))
            go(.projectCreated)
        } catch {
            Log.print.error("[Onboarding] Failed to create a project: \(error.localizedDescription, privacy: .public)")
            guard uiState.completion == nil else { return }
            analytics.track(.action(.onboardingProjectCreated, on: .onboardingProjectReview, result: .failure,
                                    parameters: AnalyticsErrorCategory.parameters(for: error)))
            uiState.errorMessage = OnboardingFlowCopy.createFailed
        }
    }

    private func freshDraft() -> OnboardingProjectDraft {
        OnboardingProjectDraft(color: .cycling(uiState.createdProjects.count))
    }

    // MARK: App lock

    /// "Turn On Face ID": the same path as Settings › Security. On success a
    /// short confirmation, then the Home; otherwise the step stays with a
    /// message (try again, or Not now).
    private func enableAppLock() async {
        guard uiState.step == .appLock, !uiState.isEnablingAppLock, !uiState.didEnableAppLock else { return }
        let kind: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(uiState.appLockBiometry.analyticsValue)]
        tap(.onboardingAppLockEnable, kind)
        uiState.appLockMessage = nil
        uiState.isEnablingAppLock = true
        let outcome = await appLock.setEnabled(true)
        uiState.isEnablingAppLock = false
        guard uiState.completion == nil else { return }
        let result: AnalyticsResult
        switch outcome {
        case .success:   result = .success
        case .cancelled: result = .cancelled
        case .failed:    result = .failure
        }
        analytics.track(.action(.onboardingAppLockEnabled, on: .onboardingAppLock, result: result, parameters: kind))
        guard outcome == .success else {
            uiState.appLockMessage = outcome == .cancelled
                ? OnboardingFlowCopy.appLockCancelled : OnboardingFlowCopy.appLockFailed
            return
        }
        uiState.didEnableAppLock = true
        try? await Task.sleep(for: appLockConfirmationDelay)
        finish(uiState.pendingCompletion ?? .finished)
    }

    // MARK: Push

    func pushDidFinish(_ result: PushOnboardingResult) {
        guard uiState.step == .push, uiState.pushResult == nil, uiState.completion == nil else { return }
        uiState.pushResult = result
        Log.print.info("[Onboarding] Push pages ended: \(result.rawValue, privacy: .public)")
        finish(uiState.pendingCompletion ?? .finished)
    }

    // MARK: Finish

    /// Ends the onboarding, through the push pages, then the app lock step,
    /// when they are offered.
    private func finish(_ result: OnboardingCompletion) {
        guard uiState.completion == nil else { return }
        if uiState.showsPush, uiState.pushResult == nil, uiState.step != .push, uiState.step != .appLock {
            uiState.pendingCompletion = result
            go(.push)
            return
        }
        if uiState.offersAppLock, uiState.step != .appLock {
            uiState.pendingCompletion = result
            go(.appLock)
            return
        }
        analytics.track(.action(.onboardingCompleted, on: nil, parameters: [
            AnalyticsParameterKey.result: .string(result.rawValue),
            AnalyticsParameterKey.profile: .string(uiState.profile?.rawValue ?? "none"),
            AnalyticsParameterKey.count: .int(uiState.accounts.count),
            AnalyticsParameterKey.projectCount: .int(uiState.createdProjects.count),
            AnalyticsParameterKey.appLock: .bool(appLock.isEnabled),
            AnalyticsParameterKey.push: .string((uiState.pushResult ?? .skipped).rawValue)
        ]))
        analytics.track(.screenView(.home, parameters: [AnalyticsParameterKey.source: .string("onboarding")]))
        Log.print.notice("[Onboarding] Completed: \(result.rawValue, privacy: .public)")
        uiState.completion = result
    }

    // MARK: Helpers

    private func go(_ step: OnboardingStep) {
        uiState.errorMessage = nil
        uiState.step = step
        trackScreen(step)
    }

    private func trackScreen(_ step: OnboardingStep, returning: Bool = false, source: String? = nil) {
        // The push pages report their own screens (`onboarding_push`, page 1–3, …).
        guard uiState.completion == nil, step != .push else { return }
        var parameters = step.screenParameters
        if step == .appLock { parameters[AnalyticsParameterKey.kind] = .string(uiState.appLockBiometry.analyticsValue) }
        if returning { parameters[AnalyticsParameterKey.returning] = .bool(true) }
        if let source { parameters[AnalyticsParameterKey.source] = .string(source) }
        analytics.track(.screenView(step.analyticsScreen, parameters: parameters))
    }

    private func tap(_ button: AnalyticsButton, _ parameters: [String: AnalyticsValue] = [:]) {
        guard uiState.completion == nil else { return }
        analytics.track(.buttonTap(button, on: uiState.step.analyticsScreen, parameters: parameters))
    }

    /// `false` when the accounts could not be read (the last list stays).
    /// A different set of accounts drops the cached Firebase apps.
    @discardableResult
    private func reloadAccounts() async -> Bool {
        do {
            let accounts = try await storage.fetchAll(AccountModel.self)
            if Set(accounts.map(\.id)) != Set(uiState.accounts.map(\.id)) {
                firebaseIdentifiersCache = nil
            }
            uiState.accounts = accounts
            return true
        } catch {
            Log.print.error("[Onboarding] Failed to read the accounts: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
