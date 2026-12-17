import Combine
import Foundation
@testable import StackConnect

/// `SupporterStatusProviding` + `SupporterStatusRefreshing` with a scripted
/// state: set `state` to publish a change; counts the refreshes.
@MainActor
final class StubSupporterStatus: SupporterStatusProviding, SupporterStatusRefreshing {

    @Published var state: SupporterState
    private(set) var refreshCount = 0

    init(_ state: SupporterState = .notSupporter) {
        self.state = state
    }

    var supporterState: SupporterState { state }

    var supporterStatePublisher: AnyPublisher<SupporterState, Never> {
        $state.eraseToAnyPublisher()
    }

    func refreshSupporterState() async {
        refreshCount += 1
    }
}

/// `ActiveSubscriptionReading` answering a fixed value.
struct StubActiveSubscriptionReader: ActiveSubscriptionReading {
    var groupName: String
    var isActive: Bool

    func hasActiveSubscription() async -> Bool { isActive }
}
