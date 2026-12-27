import Foundation
import Observation

/// The workspace windows open now, in the order they opened, which the next launch reopens. Each window's open file is
/// its workspace's `WorkspaceViewState.selectedFile`.
///
/// Quitting closes every window, and those closes must not empty the set: `beginTermination()` freezes it first.
@MainActor
@Observable
public final class RestoreSetStore {
    public private(set) var windows: [WorkspaceRef]
    @ObservationIgnored private let file: StateFile<[WorkspaceRef]>
    @ObservationIgnored private var isTerminating = false

    public init(fileURL: URL) {
        file = StateFile(url: fileURL)
        windows = file.load() ?? []
    }

    /// Takes the set once a file unread at launch reads.
    public func readAgain() {
        file.readAgain { windows = $0 ?? [] }
    }

    public func windowOpened(_ workspace: WorkspaceRef) {
        readAgain()
        guard !isTerminating, !windows.contains(workspace) else {
            return
        }
        windows.append(workspace)
        persist()
    }

    public func windowClosed(_ workspace: WorkspaceRef) {
        readAgain()
        guard !isTerminating, windows.contains(workspace) else {
            return
        }
        windows.removeAll { $0 == workspace }
        persist()
    }

    /// Replaces a window's workspace in place, as when its folder moved.
    public func workspaceMoved(from old: WorkspaceRef, to new: WorkspaceRef) {
        readAgain()
        guard let index = windows.firstIndex(of: old) else {
            return
        }
        windows[index] = new
        windows = windows.enumerated().filter { $0.offset == index || $0.element != new }.map(\.element)
        persist()
    }

    /// Makes `windows` the set, as when launch opened what Finder handed over instead of restoring: the next launch
    /// reopens what's open now, not what was open before.
    public func replace(with windows: [WorkspaceRef]) {
        readAgain()
        var unique: [WorkspaceRef] = []
        for workspace in windows where !unique.contains(workspace) {
            unique.append(workspace)
        }
        guard unique != self.windows else {
            return
        }
        self.windows = unique
        persist()
    }

    /// Stops recording window closes, so the windows quitting closes stay in the set for the next launch.
    public func beginTermination() {
        isTerminating = true
    }

    /// Records window closes again, after a quit was cancelled.
    public func cancelTermination() {
        isTerminating = false
    }

    private func persist() {
        try? file.save(windows)
    }
}
