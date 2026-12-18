import Foundation
@testable import StackConnect

// Doubles of StackConnect Push billing (plan `push-billing.md` A1–A3).
// Fictional values only.

/// Scripted JWS list (`Transaction.currentEntitlements` of the group).
final class StubPushEntitlementTransactions: PushEntitlementTransactionsReading, @unchecked Sendable {
    var jws: [String]
    private(set) var reads = 0

    init(jws: [String] = []) {
        self.jws = jws
    }

    func currentTransactionJWS() async -> [String] {
        reads += 1
        return jws
    }
}

@MainActor
final class InMemoryPushEntitlementReportPendingStore: PushEntitlementReportPendingStoring {
    var isPending = false
}

/// `PushEntitlementSyncing` with a scripted outcome and recorded triggers.
@MainActor
final class MockPushEntitlementSync: PushEntitlementSyncing {
    var outcome: PushEntitlementReportOutcome = .skipped
    private(set) var triggers: [PushEntitlementReportTrigger] = []

    func report(_ trigger: PushEntitlementReportTrigger) async -> PushEntitlementReportOutcome {
        triggers.append(trigger)
        return outcome
    }
}

@MainActor
final class InMemoryPushLapsePromptStore: PushLapsePromptStoring {
    private(set) var shown: [Date] = []

    func wasShown(for lapsedAt: Date) -> Bool { shown.contains(lapsedAt) }
    func markShown(for lapsedAt: Date) { shown.append(lapsedAt) }
}

@MainActor
final class MockPushWebhooksRemover: PushWebhooksRemoving {
    private(set) var calls = 0

    func removeEveryWebhook() async -> PushHookRemovalReport {
        calls += 1
        return .none
    }
}

/// `PushAccessResolving` with a scripted status.
@MainActor
final class MockPushAccessResolver: PushAccessResolving {
    /// The status answered for a relay status that can't push.
    var blockedStatus: PushSettingsStatus = .subscriptionRequired(ownerId: "owner-1")
    var prompt: PushSettingsLapsePrompt?
    private(set) var statusReads = 0
    private(set) var removeCalls = 0
    private(set) var flowRequests = 0

    func status(for status: PushRelayDeviceStatus) async -> PushSettingsStatus {
        statusReads += 1
        return status.canPush ? .ready : blockedStatus
    }

    func lapsePrompt(for status: PushRelayDeviceStatus) -> PushSettingsLapsePrompt? {
        defer { prompt = nil }
        return prompt
    }

    func removeWebhooks() async {
        removeCalls += 1
    }

    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest {
        flowRequests += 1
        return PushSubscriptionFlowRequest(context: PushOnboardingContext(profile: nil, connected: .stores, origin: .pushSettings))
    }
}

extension PushRelayDeviceStatus {
    /// Registered, `canPush` as given, with an optional subscription.
    static func fixture(canPush: Bool, entitlement: PushRelayEntitlement? = nil) -> PushRelayDeviceStatus {
        PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox, canPush: canPush,
                              hasPushToStartToken: false, entitlement: entitlement)
    }
}
