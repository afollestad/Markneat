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
    @ObservationIgnored private let file: StoredJSON<[WorkspaceRef]>
    @ObservationIgnored private var isTerminating = false

    public init(fileURL: URL) {
        file = StoredJSON(url: fileURL)
        windows = file.load() ?? []
    }

    public func windowOpened(_ workspace: WorkspaceRef) {
        guard !isTerminating, !windows.contains(workspace) else {
            return
        }
        windows.append(workspace)
        persist()
    }

    public func windowClosed(_ workspace: WorkspaceRef) {
        guard !isTerminating, windows.contains(workspace) else {
            return
        }
        windows.removeAll { $0 == workspace }
        persist()
    }

    /// Replaces a window's workspace in place, as when its folder moved.
    public func workspaceMoved(from old: WorkspaceRef, to new: WorkspaceRef) {
        guard let index = windows.firstIndex(of: old) else {
            return
        }
        windows[index] = new
        windows = windows.enumerated().filter { $0.offset == index || $0.element != new }.map(\.element)
        persist()
    }

    /// Stops recording window closes, so the windows quitting closes stay in the set for the next launch.
    public func beginTermination() {
        isTerminating = true
    }

    private func persist() {
        try? file.save(windows)
    }
}
