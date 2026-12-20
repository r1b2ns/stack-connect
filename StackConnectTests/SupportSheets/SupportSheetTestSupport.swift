import SwiftUI
@testable import StackConnect

/// In-memory store.
@MainActor
final class InMemorySupportSheetStore: SupportSheetStoring {
    var state: SupportSheetState
    private(set) var saves = 0

    init(_ state: SupportSheetState = SupportSheetState()) {
        self.state = state
    }

    func load() -> SupportSheetState { state }

    func save(_ state: SupportSheetState) {
        saves += 1
        self.state = state
    }
}

/// A launch counter at a fixed launch.
@MainActor
final class StubLaunchCounter: LaunchCounting {
    var launchCount: Int
    var hasRegisteredLaunch: Bool

    init(launchCount: Int, hasRegisteredLaunch: Bool = true) {
        self.launchCount = launchCount
        self.hasRegisteredLaunch = hasRegisteredLaunch
    }
}

/// Eligibility by set; records the kinds asked.
@MainActor
final class StubSupportSheetEligibility: SupportSheetEligibilityProviding {
    var ineligible: Set<SupportSheetKind>
    private(set) var asked: [SupportSheetKind] = []

    init(ineligible: Set<SupportSheetKind> = []) {
        self.ineligible = ineligible
    }

    func isEligible(_ kind: SupportSheetKind) async -> Bool {
        asked.append(kind)
        return !ineligible.contains(kind)
    }
}

/// Captures the sheet actions instead of drawing anything.
@MainActor
final class SpySupportSheetViewBuilder: SupportSheetViewBuilding {
    private(set) var kinds: [SupportSheetKind] = []
    private(set) var contexts: [SupportSheetPresentationContext] = []
    var notNow: (() -> Void)?
    var primary: (() -> Void)?
    var close: (() -> Void)?

    func makeSupportSheet(kind: SupportSheetKind, context: SupportSheetPresentationContext,
                          onNotNow: @escaping () -> Void, onPrimary: @escaping () -> Void,
                          onClose: @escaping () -> Void) -> AnyView {
        kinds.append(kind)
        contexts.append(context)
        notNow = onNotNow
        primary = onPrimary
        close = onClose
        return AnyView(EmptyView())
    }
}
