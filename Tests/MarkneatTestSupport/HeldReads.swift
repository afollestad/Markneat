import Foundation
import Observation
import Synchronization

/// Holds coordinated reads of a file, as a cloud provider downloading it does, until the test lets them go, or for at
/// most 90 seconds, so a read made on the main actor ends the wait rather than the test; longer than the `waitUntil`s a
/// test makes before letting go, as a busy test process can take seconds to reach the main actor. Holding `writes`, it
/// holds coordinated writes instead (a move, a delete), as an app saving the file would, letting reads through.
///
/// Given `whileHeld`, it runs that on each access it holds, with how many it has held, then lets the access through: so a
/// test acts while the access waits (cancelling the work that made it) on the presenter's own queue, never waiting on the
/// main actor to let go, and can make the access from the main actor itself.
public nonisolated final class HeldReads: NSObject, NSFilePresenter, @unchecked Sendable {
    public let presentedItemURL: URL?
    public let presentedItemOperationQueue = OperationQueue()
    public let state: HoldState
    private let holdsWrites: Bool
    private let whileHeld: (@Sendable (Int) -> Void)?
    private let count = Mutex(0)
    private let release = DispatchSemaphore(value: 0)

    @MainActor
    public init(of file: URL, writes: Bool = false, whileHeld: (@Sendable (Int) -> Void)? = nil) {
        presentedItemURL = file
        state = HoldState()
        holdsWrites = writes
        self.whileHeld = whileHeld
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    /// How many accesses it has held so far, counted as each is held, where `state` counts them once the main actor hears.
    public var held: Int {
        count.withLock { $0 }
    }

    public func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        if !holdsWrites {
            hold()
        }
        reader(nil)
    }

    public func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        if holdsWrites {
            hold()
        }
        writer(nil)
    }

    private func hold() {
        let held = count.withLock { count in
            count += 1
            return count
        }
        let state = state
        Task { @MainActor in
            state.holding += 1
        }
        if let whileHeld {
            whileHeld(held)
            return
        }
        if release.wait(timeout: .now() + 90) == .timedOut {
            Task { @MainActor in
                state.gaveUp += 1
            }
        }
    }

    public func letGo() {
        release.signal()
    }

    public func stop() {
        NSFileCoordinator.removeFilePresenter(self)
        release.signal()
    }
}

/// Reads `HeldReads` held, and gave up holding, observably, for `waitUntil`.
@MainActor
@Observable
public final class HoldState {
    public var holding = 0
    public var gaveUp = 0

    public init() {}
}
