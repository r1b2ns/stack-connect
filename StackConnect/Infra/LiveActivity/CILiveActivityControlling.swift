import ActivityKit
import Foundation

/// One CI Live Activity on screen (active or stale; ended ones are gone).
struct CILiveActivityHandle: Equatable, Sendable {
    let attributes: CIRunActivityAttributes
    let state: CIRunActivityAttributes.ContentState

    var runKey: String { attributes.runKey }

    static func == (lhs: CILiveActivityHandle, rhs: CILiveActivityHandle) -> Bool {
        lhs.attributes.runKey == rhs.attributes.runKey && lhs.state == rhs.state
    }
}

/// ActivityKit behind a protocol, so `CILiveActivityCenter`'s decisions are
/// unit tested with `MockCILiveActivities`.
@MainActor
protocol CILiveActivityControlling: AnyObject {
    /// The person allows Live Activities for the app (Settings).
    var areActivitiesEnabled: Bool { get }
    /// The CI activities still on screen (active or stale), the final ones
    /// included (they stay until the person or iOS dismisses them).
    func current() -> [CILiveActivityHandle]
    /// Requests a new activity. Throws when iOS refuses (app in the
    /// background, too many activities, Live Activities turned off).
    func start(_ attributes: CIRunActivityAttributes, state: CIRunActivityAttributes.ContentState, staleDate: Date?) throws
    func update(runKey: String, state: CIRunActivityAttributes.ContentState, staleDate: Date?) async
    /// Ends the activity and removes it from the screen at once.
    func endImmediately(runKey: String) async
}

/// The real ActivityKit side.
@MainActor
final class ActivityKitCILiveActivities: CILiveActivityControlling {

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func current() -> [CILiveActivityHandle] {
        Activity<CIRunActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .map { CILiveActivityHandle(attributes: $0.attributes, state: $0.content.state) }
    }

    func start(_ attributes: CIRunActivityAttributes, state: CIRunActivityAttributes.ContentState, staleDate: Date?) throws {
        _ = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: staleDate), pushType: nil)
    }

    func update(runKey: String, state: CIRunActivityAttributes.ContentState, staleDate: Date?) async {
        for activity in activities(runKey: runKey) {
            await activity.update(ActivityContent(state: state, staleDate: staleDate))
        }
    }

    func endImmediately(runKey: String) async {
        for activity in activities(runKey: runKey) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func activities(runKey: String) -> [Activity<CIRunActivityAttributes>] {
        Activity<CIRunActivityAttributes>.activities.filter { $0.attributes.runKey == runKey }
    }
}

/// Does nothing: the unit-test host (never touches the simulator's real
/// activities).
@MainActor
final class DisabledCILiveActivities: CILiveActivityControlling {
    var areActivitiesEnabled: Bool { false }
    func current() -> [CILiveActivityHandle] { [] }
    func start(_ attributes: CIRunActivityAttributes, state: CIRunActivityAttributes.ContentState, staleDate: Date?) throws {}
    func update(runKey: String, state: CIRunActivityAttributes.ContentState, staleDate: Date?) async {}
    func endImmediately(runKey: String) async {}
}
