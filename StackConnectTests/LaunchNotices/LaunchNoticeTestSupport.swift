import SwiftUI
@testable import StackConnect

/// A provider answering what the test says, recording what the center did.
@MainActor
final class FakeLaunchNoticeProvider: LaunchNoticeProviding {

    let id: String
    let level: LaunchNoticeLevel
    let trigger: LaunchNoticeTrigger
    let presentation: LaunchNoticePresentation
    weak var center: LaunchNoticeCenter?

    /// Offers a notice while `true`; cleared once presented.
    var isPending: Bool
    /// Runs inside `candidate`, before answering (to change the scene meanwhile).
    var onCandidate: (() -> Void)?
    private(set) var candidateCalls = 0
    private(set) var presented: [LaunchNotice] = []
    private(set) var finished: [(LaunchNotice, LaunchNoticeOutcome)] = []

    init(_ id: String, level: LaunchNoticeLevel, trigger: LaunchNoticeTrigger = .anyTime,
         presentation: LaunchNoticePresentation = .sheet, isPending: Bool = true) {
        self.id = id
        self.level = level
        self.trigger = trigger
        self.presentation = presentation
        self.isPending = isPending
    }

    func candidate(context: LaunchNoticeContext) async -> LaunchNotice? {
        candidateCalls += 1
        onCandidate?()
        guard isPending else { return nil }
        return LaunchNotice(providerId: id, level: level, presentation: presentation)
    }

    func didPresent(_ notice: LaunchNotice) {
        isPending = false
        presented.append(notice)
    }

    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {
        finished.append((notice, outcome))
    }

    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView {
        AnyView(EmptyView())
    }
}

/// The inputs of a center under test, all mutable.
@MainActor
final class LaunchNoticeTestScene {
    var isLocked = false
    var isPresenting = false
    /// Called on every sleep (settle or probe retry), with its duration.
    var onSleep: ((Duration) -> Void)?
    private(set) var sleeps: [Duration] = []
    var now = ContinuousClock.now

    func makeCenter(settleDelay: Duration = .zero) -> LaunchNoticeCenter {
        LaunchNoticeCenter(
            isLocked: { [unowned self] in self.isLocked },
            isScenePresenting: { [unowned self] in self.isPresenting },
            settleDelay: settleDelay,
            probeRetryDelay: .seconds(1),
            sleep: { [unowned self] duration in
                self.sleeps.append(duration)
                self.now += duration
                self.onSleep?(duration)
                await Task.yield()
            },
            now: { [unowned self] in self.now }
        )
    }
}

/// Records the center calls made by `PostSyncPrompts`.
@MainActor
final class SpyLaunchNoticeArbiter: LaunchNoticeArbitrating {
    var grants = true
    private(set) var claims: [LaunchNoticeLevel] = []
    private(set) var syncEnds = 0

    func claimInstantSlot(level: LaunchNoticeLevel, providerId: String) -> Bool {
        claims.append(level)
        return grants
    }

    func successfulForegroundSyncDidEnd() {
        syncEnds += 1
    }
}
