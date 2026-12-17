import Foundation
import StackProtocols

// MARK: - Protocol

/// The fork sheet (plan `code-repositories-and-feed.md`, phase 4, Main
/// board): destination, name, "Default Branch Only", Create Fork →
/// "Creating Fork…" → "Fork Created" with "Open Fork"; a failure offers
/// Try Again; a token that only reads gets "This token only reads".
@MainActor
protocol CodeForkViewModelProtocol: ObservableObject {
    var uiState: CodeForkUiState { get }
    /// The account (the token wizard of the read-only sheet).
    var account: AccountModel { get }
    /// The destinations (first appearance, and Try Again after a failure).
    func load() async
    func select(_ destination: CodeForkDestination)
    func setName(_ name: String)
    func setDefaultBranchOnly(_ isOn: Bool)
    /// Create Fork, and Try Again after a failure.
    func create()
    /// Back to the form after a failure.
    func editAfterFailure()
    func closeReadOnlySheet(updateToken: Bool)
    func readOnlySheetDidDismiss()
    func tokenUpdateDidFinish()
    // Taps tracked on `codeFork`.
    func trackDestination(_ destination: CodeForkDestination)
    func trackDefaultBranchOnly(_ isOn: Bool)
    func trackCreate()
    func trackOpenFork()
}

// MARK: - UiState

enum CodeForkPhase: Equatable {
    case form
    case creating
    case done(CodeRepository)
    case failed(String)
}

struct CodeForkUiState: Equatable {
    let repository: CodeRepository

    var destinations: [CodeForkDestination] = []
    var isLoadingDestinations = false
    var hasLoadedDestinations = false
    var destinationsError: String?
    var selectedId: String?

    var name: String
    /// The user typed a name: picking a destination no longer suggests one.
    var isNameEdited = false
    var defaultBranchOnly = true
    var phase: CodeForkPhase = .form
    var tokenFlow = CodeReadOnlyTokenFlow()

    init(repository: CodeRepository) {
        self.repository = repository
        self.name = repository.name
    }

    var host: CodeHostKind { repository.host }

    var selected: CodeForkDestination? {
        destinations.first { $0.id == selectedId }
    }

    /// GitHub and GitLab can copy only the default branch.
    var supportsDefaultBranchOnly: Bool { host != .azureDevOps && repository.defaultBranch != nil }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A name the hosts accept: not empty, no slash.
    var isNameValid: Bool { !trimmedName.isEmpty && !trimmedName.contains("/") }

    var canCreate: Bool {
        phase == .form && isNameValid && selected.map { !$0.isDisabled } == true
    }

    var isBusy: Bool { phase == .creating }

    /// Some destination can't be picked (GitHub: the owner).
    var hasDisabledDestination: Bool { destinations.contains(where: \.isDisabled) }

    /// Where the fork will be: "my-org/trailhead-ios",
    /// "group/trailhead-android", "organization/Project/Trailhead".
    var forkPath: String? {
        guard let selected, isNameValid else { return nil }
        switch host {
        case .github:
            return "\(selected.name)/\(trimmedName)"
        case .gitlab:
            return "\(selected.id)/\(GitLabCodeHostProvider.projectPath(trimmedName))"
        case .azureDevOps:
            let organization = repository.fullPath.split(separator: "/").first.map(String.init) ?? ""
            return "\(organization)/\(selected.name)/\(trimmedName)"
        }
    }

    /// The name suggested for `destination`: the repository's, or
    /// "<name>-fork" where the repository already is.
    func suggestedName(for destination: CodeForkDestination) -> String {
        destination.isSource ? "\(repository.name)-fork" : repository.name
    }
}

// MARK: - Implementation

@MainActor
final class CodeForkViewModel: CodeForkViewModelProtocol, Identifiable {

    @Published private(set) var uiState: CodeForkUiState

    nonisolated let id = UUID()
    private let runner: CodeDiscoveryWriteRunner
    private let analytics: AnalyticsTracking
    private let waiter: CodeForkWaiter
    private let onForked: (CodeRepository) -> Void
    /// The fork in flight (tests await it).
    private(set) var createTask: Task<Void, Never>?

    init(runner: CodeDiscoveryWriteRunner, analytics: AnalyticsTracking = AnalyticsService.shared,
         waiter: CodeForkWaiter = CodeForkWaiter(), onForked: @escaping (CodeRepository) -> Void = { _ in }) {
        self.runner = runner
        self.analytics = analytics
        self.waiter = waiter
        self.onForked = onForked
        self.uiState = CodeForkUiState(repository: runner.repository)
    }

    var account: AccountModel { runner.account }

    func load() async {
        guard !uiState.isLoadingDestinations else { return }
        guard let writer = runner.writer() else {
            uiState.destinationsError = CodeBrowsingCopy.noCredentials
            uiState.hasLoadedDestinations = true
            return
        }
        uiState.isLoadingDestinations = true
        uiState.destinationsError = nil
        let repository = uiState.repository
        do {
            let destinations = try await writer.forkDestinations(for: repository)
            uiState.destinations = destinations
            if uiState.selected.map({ $0.isDisabled }) ?? true,
               let first = destinations.first(where: { !$0.isDisabled }) {
                select(first)
            }
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeFork] Destinations failed: \(codeHostError.category, privacy: .public)")
            uiState.destinationsError = codeHostError.message(host: uiState.host)
        }
        uiState.isLoadingDestinations = false
        uiState.hasLoadedDestinations = true
    }

    func select(_ destination: CodeForkDestination) {
        guard !destination.isDisabled, uiState.phase == .form else { return }
        uiState.selectedId = destination.id
        if !uiState.isNameEdited {
            uiState.name = uiState.suggestedName(for: destination)
        }
    }

    func setName(_ name: String) {
        guard name != uiState.name else { return }
        uiState.name = name
        uiState.isNameEdited = true
    }

    func setDefaultBranchOnly(_ isOn: Bool) {
        uiState.defaultBranchOnly = isOn
    }

    func create() {
        guard createTask == nil else { return }
        if case .failed = uiState.phase { uiState.phase = .form }
        guard uiState.canCreate, let destination = uiState.selected else { return }
        guard !runner.isKnownReadOnly else {
            uiState.tokenFlow.showSheet()
            return
        }
        uiState.phase = .creating
        let repository = uiState.repository
        let name = uiState.trimmedName
        let defaultBranchOnly = uiState.supportsDefaultBranchOnly && uiState.defaultBranchOnly
        let waiter = waiter
        let write = CodeDiscoveryWrite.fork(defaultBranchOnly: uiState.supportsDefaultBranchOnly ? defaultBranchOnly : nil)
        createTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await runner.perform(write, screen: .codeFork) { writer in
                let created = try await writer.fork(repository, into: destination.namespace, name: name,
                                                    defaultBranchOnly: defaultBranchOnly)
                return try await waiter.waitUntilReady(created, writer: writer)
            }
            createTask = nil
            switch outcome {
            case .succeeded(let fork):
                uiState.phase = .done(fork)
                onForked(fork)
            case .needsWriteAccess:
                uiState.phase = .form
                uiState.tokenFlow.showSheet()
            case .failed(let error):
                uiState.phase = .failed(error.message(host: uiState.host))
            }
        }
    }

    func editAfterFailure() {
        if case .failed = uiState.phase { uiState.phase = .form }
    }

    func closeReadOnlySheet(updateToken: Bool) {
        uiState.tokenFlow.closeSheet(updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        uiState.tokenFlow.sheetDidDismiss()
    }

    func tokenUpdateDidFinish() {
        uiState.tokenFlow.tokenUpdateDidFinish()
        runner.tokenChanged()
    }

    // MARK: - Analytics

    func trackDestination(_ destination: CodeForkDestination) {
        trackTap(.forkDestination, [AnalyticsParameterKey.kind: .string(destination.kind.rawValue)])
    }

    func trackDefaultBranchOnly(_ isOn: Bool) {
        trackTap(.forkDefaultBranchOnly, [AnalyticsParameterKey.enabled: .bool(isOn)])
    }

    func trackCreate() {
        trackTap(.createFork, [:])
    }

    func trackOpenFork() {
        trackTap(.openFork, [:])
    }

    private func trackTap(_ button: AnalyticsButton, _ parameters: [String: AnalyticsValue]) {
        analytics.track(.buttonTap(button, on: .codeFork, parameters: parameters))
    }
}
