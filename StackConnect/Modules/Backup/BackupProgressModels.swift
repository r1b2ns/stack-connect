import SwiftUI

// MARK: - UiState

/// What a backup progress screen shows (export and import): the header, the
/// accounts card (import with accounts), the steps and the bar. Built and
/// moved forward by the screen's ViewModel from the exporter's / restorer's
/// events.
struct BackupProgressUiState: Equatable {

    enum Kind: Equatable {
        case export
        case `import`
    }

    var kind: Kind
    var eyebrow: String
    var title: String
    var subtitle: String
    var steps: [StackBlockingTaskStep]
    var accounts: [BackupProgressAccount] = []
    /// 0…1 of the running step done so far (the accounts step: accounts
    /// finished over accounts selected).
    var activeFraction: Double = 0

    var stepCount: Int { steps.count }

    /// 1-based: the running step, else the last finished one.
    var stepNumber: Int {
        if let index = steps.firstIndex(where: { $0.state == .active }) { return index + 1 }
        return min(finishedCount, stepCount)
    }

    var finishedCount: Int {
        steps.filter { [.done, .warning, .failed].contains($0.state) }.count
    }

    /// 0…1, over every step.
    var progress: Double {
        guard stepCount > 0 else { return 0 }
        let active = steps.contains { $0.state == .active } ? min(max(activeFraction, 0), 1) : 0
        return min((Double(finishedCount) + active) / Double(stepCount), 1)
    }

    var counterText: String {
        guard stepCount > 0 else { return "" }
        return StackBlockingTaskCopy.stepCounter(max(stepNumber, 1), of: stepCount)
    }

    var percentText: String { StackBlockingTaskCopy.percent(progress) }

    var activeStep: StackBlockingTaskStep? { steps.first { $0.state == .active } }

    /// The account running now, kept in view.
    var runningAccountId: String? { accounts.first { $0.status == .importing }?.id }

    func step(_ id: String) -> StackBlockingTaskStep? { steps.first { $0.id == id } }

    /// Moves step `id` to `state` (and its detail, when given).
    mutating func update(_ id: String, state: StackStepState, detail: String? = nil) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[index].state = state
        if let detail { steps[index].detail = detail }
        if state == .active { activeFraction = 0 }
    }

    mutating func updateAccount(_ id: String, status: BackupProgressAccount.Status) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].status = status
    }
}

/// An account of the import's accounts card.
struct BackupProgressAccount: Equatable, Identifiable {

    enum Status: Equatable {
        case waiting
        case importing
        case imported
        /// Imported over the account already on this iPhone.
        case replaced
        /// A personal login, imported without its sign-in.
        case importedSignIn
        case skipped
        case failed(BackupImportFailure)
    }

    /// The file's account id.
    let id: String
    let name: String
    let provider: ProviderType
    var status: Status = .waiting
}

// MARK: - Pacing

/// How fast a progress screen moves on: real events, each finished step
/// shown at least `stepPause` so a fast one can be read. `0` in a unit-test
/// host; the DEBUG fake data mode can slow it down
/// (`-StackFakeBackupStepPause <seconds>`).
enum BackupProgressPacing {

    static var stepPause: TimeInterval {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return 0 }
        #if DEBUG
        if let pause = FakeBackupStepPause.current { return pause }
        #endif
        return 0.35
    }

    static let sleep: @MainActor (TimeInterval) async -> Void = { seconds in
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }
}

// MARK: - View

/// The app-blocking progress of a backup export or import, built like the
/// account deletion screen: header and bar pinned at the top, the lock
/// footer at the bottom, the accounts and steps scrolling in between. While
/// it shows nothing else of the app can be reached (no back, no swipe, no
/// tab bar, no interactive dismiss) and the screen stays on.
struct BackupProgressView: View {

    let state: BackupProgressUiState
    /// `backup.export.progress` / `backup.import.progress`.
    let identifier: String

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
            StackBlockingTaskRunningLayout {
                StackBlockingTaskHeader(iconName: state.kind == .export ? "arrow.up.doc.fill" : "arrow.down.doc.fill",
                                        iconColor: state.kind == .export ? .blue : .green,
                                        eyebrow: state.eyebrow, title: state.title, subtitle: state.subtitle)
            } progress: {
                StackBlockingTaskProgress(progress: state.progress, counterText: state.counterText,
                                          percentText: state.percentText, accessibilityIdentifier: "\(identifier).bar")
            } content: {
                StackBlockingTaskScroll(scrollTarget: state.runningAccountId) {
                    if !state.accounts.isEmpty {
                        StackBlockingTaskAccountsCard(rows: state.accounts.map(Self.row), accessibilityIdentifier: "\(identifier).accounts")
                    }
                    StackBlockingTaskStepsCard(steps: state.steps, accessibilityIdentifier: "\(identifier).steps")
                }
            } footer: {
                StackBlockingTaskFooter(text: StackBlockingTaskCopy.lockedFooter)
            }
        }
        .accessibilityIdentifier(identifier)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .interactiveDismissDisabled(true)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        // VoiceOver hears each step as it starts, as on the deletion screen.
        .onChange(of: state.activeStep?.id) { _, _ in
            guard let step = state.activeStep else { return }
            AccessibilityNotification.Announcement(step.title).post()
        }
    }

    private static func row(_ account: BackupProgressAccount) -> StackBlockingTaskAccountRow {
        let text: String
        let tone: StackBlockingTaskAccountRow.Tone
        switch account.status {
        case .waiting:        (text, tone) = (StackBlockingTaskCopy.waiting, .waiting)
        case .importing:      (text, tone) = (BackupProgressCopy.importing, .running)
        case .imported:       (text, tone) = (BackupProgressCopy.imported, .success)
        case .replaced:       (text, tone) = (BackupProgressCopy.replaced, .success)
        case .importedSignIn: (text, tone) = (BackupProgressCopy.importedSignIn, .warning)
        case .skipped:        (text, tone) = (BackupProgressCopy.skipped, .waiting)
        case .failed(let failure): (text, tone) = (BackupProgressCopy.failed(failure), .danger)
        }
        return StackBlockingTaskAccountRow(id: account.id, name: account.name, iconName: account.provider.iconName,
                                           iconColor: account.provider.color, statusText: text, tone: tone)
    }
}
