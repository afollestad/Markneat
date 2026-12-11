import Foundation

/// A file presenter on a workspace folder, for an iOS build, which has no FSEvents: it hears of changes other apps and
/// file providers make through `NSFileCoordinator`, coalesced over `latency`.
///
/// While suspended (`suspend()`, as the app goes to the background) it presents nothing, so coordinators never wait on a
/// suspended app; `resume()` asks for a rescan of everything, since what changed meanwhile went unheard. File coordination
/// holds a presenter until `stop()`, so letting go of the monitor never stops it.
public final class PresenterWorkspaceMonitor: NSObject, NSFilePresenter, WorkspaceChangeMonitor, @unchecked Sendable {
    public static let factory: WorkspaceChangeMonitorFactory = { url, onChange in
        PresenterWorkspaceMonitor(url: url, latency: 0.3, onChange: onChange)
    }

    public let presentedItemURL: URL?
    public let presentedItemOperationQueue: OperationQueue
    private let rootRealPath: String
    private let latency: TimeInterval
    private let onChange: @MainActor ([WorkspaceFileEvent]) -> Void
    /// Guards everything below; the operation queue runs on it.
    private let queue = DispatchQueue(label: "com.afollestad.markneat.workspace-presenter")
    private var pending: [WorkspaceFileEvent] = []
    private var isPresenting = false

    public init(url: URL, latency: TimeInterval, onChange: @escaping @MainActor ([WorkspaceFileEvent]) -> Void) {
        presentedItemURL = url
        rootRealPath = FileTreeLister.realPath(of: url)
        self.latency = latency
        self.onChange = onChange
        presentedItemOperationQueue = OperationQueue()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
        super.init()
        presentedItemOperationQueue.underlyingQueue = queue
        resume(rescanning: false)
    }

    public func stop() {
        suspend()
    }

    public func suspend() {
        let wasPresenting = queue.sync {
            defer { isPresenting = false; pending = [] }
            return isPresenting
        }
        if wasPresenting {
            NSFileCoordinator.removeFilePresenter(self)
        }
    }

    public func resume() {
        resume(rescanning: true)
    }

    private func resume(rescanning: Bool) {
        let wasPresenting = queue.sync {
            defer { isPresenting = true }
            return isPresenting
        }
        guard !wasPresenting else {
            return
        }
        NSFileCoordinator.addFilePresenter(self)
        if rescanning {
            queue.async { self.add(WorkspaceFileEvent(path: self.rootRealPath, flags: [.mustRescan, .isDirectory])) }
        }
    }

    // MARK: - NSFilePresenter

    public func presentedSubitemDidAppear(at url: URL) {
        add(event(at: url, [.created]))
    }

    /// Told of a creation, a deletion, or a write alike, so whether the item is there says which.
    public func presentedSubitemDidChange(at url: URL) {
        add(event(at: url, FileManager.default.fileExists(atPath: url.path) ? [.created, .modified] : [.removed]))
    }

    public func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        add(event(at: oldURL, [.renamed]))
        add(event(at: newURL, [.renamed]))
    }

    public func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        add(event(at: url, [.removed]))
        completionHandler(nil)
    }

    public func presentedItemDidMove(to newURL: URL) {
        add(WorkspaceFileEvent(path: rootRealPath, flags: [.rootChanged, .isDirectory]))
    }

    public func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        add(WorkspaceFileEvent(path: rootRealPath, flags: [.rootChanged, .isDirectory]))
        completionHandler(nil)
    }

    // MARK: - Delivery

    /// The parent's real path and the item's name: a removed item has no real path of its own to read.
    private func event(at url: URL, _ flags: WorkspaceFileEvent.Flags) -> WorkspaceFileEvent {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let path = (FileTreeLister.realPath(of: url.deletingLastPathComponent()) as NSString).appendingPathComponent(url.lastPathComponent)
        return WorkspaceFileEvent(path: path, flags: exists && isDirectory.boolValue ? flags.union(.isDirectory) : flags)
    }

    /// Runs on `queue`.
    private func add(_ event: WorkspaceFileEvent) {
        guard isPresenting else {
            return
        }
        pending.append(event)
        if pending.count == 1 {
            queue.asyncAfter(deadline: .now() + latency) { [weak self] in
                self?.flush()
            }
        }
    }

    private func flush() {
        guard isPresenting, !pending.isEmpty else {
            return
        }
        let batch = pending
        pending = []
        Task { @MainActor [onChange] in
            onChange(batch)
        }
    }
}
