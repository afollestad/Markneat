import Foundation
import Observation

/// Holds coordinated reads of a file, as a cloud provider downloading it does, until the test lets them go, or for at
/// most 5 seconds, so a read made on the main actor ends the wait rather than the test. Holding `writes`, it holds
/// coordinated writes instead (a move, a delete), as an app saving the file would, letting reads through.
public nonisolated final class HeldReads: NSObject, NSFilePresenter, @unchecked Sendable {
    public let presentedItemURL: URL?
    public let presentedItemOperationQueue = OperationQueue()
    public let state: HoldState
    private let holdsWrites: Bool
    private let release = DispatchSemaphore(value: 0)

    @MainActor
    public init(of file: URL, writes: Bool = false) {
        presentedItemURL = file
        state = HoldState()
        holdsWrites = writes
        super.init()
        NSFileCoordinator.addFilePresenter(self)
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
        let state = state
        Task { @MainActor in
            state.holding += 1
        }
        if release.wait(timeout: .now() + 5) == .timedOut {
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
}
