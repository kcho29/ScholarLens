import Foundation
import Synchronization

/// Holds a current value and tells every listener about each change, in order.
final class StateBroadcaster<State: Sendable & Equatable>: Sendable {
    private struct Storage {
        var current: State
        var listeners: [UUID: AsyncStream<State>.Continuation] = [:]
    }

    private let storage: Mutex<Storage>

    init(_ initial: State) { storage = Mutex(Storage(current: initial)) }

    var current: State { storage.withLock { $0.current } }

    func send(_ state: State) {
        storage.withLock {
            guard $0.current != state else { return }
            $0.current = state
            for listener in $0.listeners.values { listener.yield(state) }
        }
    }

    func stream() -> AsyncStream<State> {
        AsyncStream { continuation in
            let id = UUID()
            continuation.onTermination = { [weak self] _ in
                _ = self?.storage.withLock { $0.listeners.removeValue(forKey: id) }
            }
            storage.withLock {
                $0.listeners[id] = continuation
                continuation.yield($0.current)
            }
        }
    }
}

extension Task where Failure == any Error {
    /// The task's value, but returns as soon as the caller is cancelled. The task itself keeps going,
    /// because others may be waiting for it.
    var valueUnlessCancelled: Success {
        get async throws {
            let stream = AsyncThrowingStream<Success, any Error> { continuation in
                Task<Void, Never> {
                    do {
                        continuation.yield(try await self.value)
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
            }
            for try await value in stream { return value }
            throw _Concurrency.CancellationError()
        }
    }
}
