import Foundation
import Synchronization

/// How far a copy has got, in bytes, and a way to stop it from another thread (`CoordinatedFiles.copy(_:to:progress:)`).
///
/// Cancelling stops a copy wherever it is: between a file's chunks, and while its coordinated read still waits, as it
/// does for a file a cloud provider has to download first, which no check between files would reach.
public final class CopyProgress: Sendable {
    private struct State {
        /// Bytes of the items done, and of the file being copied.
        var copied: Int64 = 0
        var copying: Int64 = 0
        /// Bytes the whole copy takes, as far as it's known (`expect(_:)`).
        var total: Int64 = 0
        var isCancelled = false
        var isReportPending = false
        var coordinator: Coordinator?
    }

    /// The coordinator a copy waits in, which `cancel()` stops: `NSFileCoordinator.cancel()` may be called from any thread.
    private struct Coordinator: @unchecked Sendable {
        let coordinator: NSFileCoordinator
    }

    private let state = Mutex(State())
    private let onAdvance: @Sendable () -> Void

    /// `onAdvance` is called, on the copying thread, when the count moves on and no report is pending: whoever shows it
    /// takes it with `takeReport()`, so a copy's many chunks make one report at a time rather than one each.
    public init(onAdvance: @escaping @Sendable () -> Void = {}) {
        self.onAdvance = onAdvance
    }

    public var isCancelled: Bool {
        state.withLock(\.isCancelled)
    }

    /// Stops the copy as soon as it can.
    public func cancel() {
        let coordinator = state.withLock { state in
            state.isCancelled = true
            return state.coordinator
        }
        coordinator?.coordinator.cancel()
    }

    /// The bytes copied so far, of the total expected, ending the pending report.
    public func takeReport() -> (copied: Int64, total: Int64) {
        state.withLock { state in
            state.isReportPending = false
            return (state.copied + state.copying, state.total)
        }
    }

    /// Expects the copy to take `bytes` in all, worked out where it runs: a file's size can take a volume's while to read.
    public func expect(_ bytes: Int64) {
        update { $0.total = max(bytes, 0) }
    }

    /// Counts an item of `bytes` as done, in place of what was counted of it as it copied (`reach(_:)`).
    public func advance(by bytes: Int64) {
        update { state in
            state.copied += max(bytes, 0)
            state.copying = 0
        }
    }

    /// Counts `bytes` of the file being copied as copied.
    func reach(_ bytes: Int64) {
        update { $0.copying = max(bytes, 0) }
    }

    private func update(_ change: (inout State) -> Void) {
        let reports = state.withLock { state in
            change(&state)
            defer { state.isReportPending = true }
            return !state.isReportPending
        }
        if reports {
            onAdvance()
        }
    }

    /// Lets `cancel()` stop `coordinator` while a copy waits in it; `false`, holding nothing, when the copy was cancelled
    /// already.
    func waits(in coordinator: NSFileCoordinator?) -> Bool {
        state.withLock { state in
            state.coordinator = coordinator.map(Coordinator.init)
            return !state.isCancelled
        }
    }
}
