import Foundation

/// Runs async operations one after another, first in, first out: each
/// starts once the previous one has finished, awaits included. For a
/// read-modify-write over `PersistentStorable` that an actor alone can't
/// keep atomic (actors are reentrant at every `await`, so two writes could
/// both read the old state and one would be lost).
actor AsyncSerialQueue {

    private var tail: Task<Void, Never>?

    /// Runs `operation` after every operation enqueued before it.
    func run<T: Sendable>(_ operation: @escaping @Sendable () async -> T) async -> T {
        // No `await` until `tail` points at this operation: enqueueing is
        // atomic.
        let previous = tail
        let task = Task<T, Never> {
            await previous?.value
            return await operation()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }
}
