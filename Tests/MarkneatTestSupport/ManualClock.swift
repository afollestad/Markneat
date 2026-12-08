import Foundation
import Synchronization

/// A clock that moves only when a test advances it, so debounces run without waiting on real time.
///
/// `Clock.sleep(for:)` measures from `now` when the sleep starts, so a test advances only after `waitForSleepers(_:)`
/// sees the sleep registered.
public final class ManualClock: Clock, Sendable {
    public struct Instant: InstantProtocol {
        public var offset: Duration

        public func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        public func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        public static func < (lhs: Instant, rhs: Instant) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: Int
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// One waiting for the pending sleeps' deadlines to satisfy `ready`.
    private struct Waiter {
        let id: Int
        let ready: @Sendable ([Instant]) -> Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [Sleeper] = []
        var nextID = 0
        var cancelled: Set<Int> = []
        var waiters: [Waiter] = []
        var nextWaiterID = 0
        var cancelledWaiters: Set<Int> = []
    }

    private let state = Mutex(State())

    public init() {}

    public var now: Instant {
        state.withLock { $0.now }
    }

    public var minimumResolution: Duration {
        .zero
    }

    /// Sleeps not yet woken or cancelled.
    public var pendingSleepers: Int {
        state.withLock { $0.sleepers.count }
    }

    public func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let (immediate, woken) = state.withLock { state -> (Result<Void, any Error>?, [CheckedContinuation<Void, Never>]) in
                    if state.cancelled.remove(id) != nil {
                        return (.failure(CancellationError()), [])
                    }
                    if deadline <= state.now {
                        return (.success(()), [])
                    }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    let deadlines = state.sleepers.map(\.deadline)
                    let woken = state.waiters.filter { $0.ready(deadlines) }.map(\.continuation)
                    state.waiters.removeAll { $0.ready(deadlines) }
                    return (nil, woken)
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
                woken.forEach { $0.resume() }
            }
        } onCancel: {
            let sleeper = state.withLock { state -> Sleeper? in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else {
                    // Not sleeping yet, it sees this as it would sleep, and doesn't; done already, this is never read.
                    state.cancelled.insert(id)
                    return nil
                }
                return state.sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward, waking every sleep that has come due.
    public func advance(by duration: Duration) {
        let due = state.withLock { state -> [Sleeper] in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }

    /// Returns once at least `count` sleeps are pending, or once the task is cancelled, as by a test's time limit.
    public func waitForSleepers(_ count: Int) async {
        await wait { $0.count >= count }
    }

    /// Returns once a sleep until `deadline` is pending, or once the task is cancelled: unlike a count, it tells one sleep
    /// from others that come and go meanwhile.
    public func waitForSleep(until deadline: Instant) async {
        await wait { $0.contains(deadline) }
    }

    private func wait(until ready: @escaping @Sendable ([Instant]) -> Bool) async {
        let id = state.withLock { state in
            defer { state.nextWaiterID += 1 }
            return state.nextWaiterID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let ready = state.withLock { state in
                    guard state.cancelledWaiters.remove(id) == nil, !ready(state.sleepers.map(\.deadline)) else {
                        return true
                    }
                    state.waiters.append(Waiter(id: id, ready: ready, continuation: continuation))
                    return false
                }
                if ready {
                    continuation.resume()
                }
            }
        } onCancel: {
            let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
                guard let index = state.waiters.firstIndex(where: { $0.id == id }) else {
                    // Not waiting yet, it sees this as it would wait, and doesn't; done already, its id is never used again.
                    state.cancelledWaiters.insert(id)
                    return nil
                }
                return state.waiters.remove(at: index).continuation
            }
            waiter?.resume()
        }
    }
}
