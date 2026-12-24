import MarkneatKit
import Observation

/// Images on their way into a document (`BlockListEngine.insert(_:held:named:orAt:)`): the share of their bytes copied, which the app
/// shows once they take a while (a large file, one a cloud provider has to download first), and a way to stop them.
@MainActor
@Observable
public final class ImageImportProgress {
    /// The share of their bytes copied, from 0 to 1.
    public private(set) var fraction = 0.0
    /// How many images are coming in.
    public let count: Int
    /// Whether they've gone in, or not, by now.
    public private(set) var isFinished = false
    /// Called once they have.
    @ObservationIgnored public var onFinish: (() -> Void)?
    /// The copy's own count, which its thread advances.
    @ObservationIgnored package private(set) var copy = CopyProgress()
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    package init(count: Int) {
        self.count = count
        copy = CopyProgress { [weak self] in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    /// Stops them, taking back what was copied; nothing goes in.
    public func cancel() {
        copy.cancel()
    }

    /// Returns once they've gone in, or not.
    public func waitUntilFinished() async {
        guard !isFinished else {
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    package func finish() {
        guard !isFinished else {
            return
        }
        // Its last report may still be on its way.
        refresh()
        isFinished = true
        onFinish?()
        onFinish = nil
        waiting.forEach { $0.resume() }
        waiting = []
    }

    private func refresh() {
        let (copied, total) = copy.takeReport()
        fraction = total > 0 ? min(Double(copied) / Double(total), 1) : 0
    }
}
