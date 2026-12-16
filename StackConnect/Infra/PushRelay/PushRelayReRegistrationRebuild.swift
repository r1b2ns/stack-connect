import Foundation

/// Runs a service's rebuild after the relay registered the device again
/// (`.pushRelayDeviceReRegistered`: the relay hooks went with the old
/// owner). One rebuild at a time per service: a notification, or a direct
/// call, while one runs joins it instead of starting a second one.
@MainActor
final class PushRelayReRegistrationRebuild {

    private var running: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    /// Every `.pushRelayDeviceReRegistered` of `center` runs `rebuild`.
    /// Called once at launch; a second call does nothing.
    func observe(center: NotificationCenter, _ rebuild: @escaping @MainActor () async -> Void) {
        guard observer == nil else { return }
        observer = center.addObserver(forName: .pushRelayDeviceReRegistered, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.run(rebuild) }
            }
        }
    }

    /// `rebuild`, or the one already running.
    func run(_ rebuild: @escaping @MainActor () async -> Void) async {
        if let running {
            await running.value
            return
        }
        let task = Task { await rebuild() }
        running = task
        await task.value
        running = nil
    }
}
