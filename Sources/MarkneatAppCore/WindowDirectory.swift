import Foundation
import MarkneatKit

/// The workspace windows open now: which model shows which workspace, and the window each is in, so the router can
/// bring one forward and a window can point at the one holding a file.
@MainActor
package final class WindowDirectory {
    private struct Entry {
        weak var model: (any WorkspaceWindowing)?
        weak var window: (any AppWindow)?
    }

    private var entries: [Entry] = []

    package var models: [any WorkspaceWindowing] {
        entries.compactMap(\.model)
    }

    package func register(_ model: any WorkspaceWindowing) {
        prune()
        if !entries.contains(where: { $0.model === model }) {
            entries.append(Entry(model: model, window: nil))
        }
    }

    package func unregister(_ model: any WorkspaceWindowing) {
        entries.removeAll { $0.model == nil || $0.model === model }
    }

    /// Records the window `model` shows in, which can be known before the model registers as its view appears.
    package func attach(_ window: any AppWindow, to model: any WorkspaceWindowing) {
        prune()
        if let index = entries.firstIndex(where: { $0.model === model }) {
            entries[index].window = window
        } else {
            entries.append(Entry(model: model, window: window))
        }
    }

    package func model(for workspace: WorkspaceRef) -> (any WorkspaceWindowing)? {
        models.first { $0.workspace == workspace }
    }

    package func model(owning owner: SessionOwner) -> (any WorkspaceWindowing)? {
        models.first { $0.owner == owner }
    }

    package func window(of model: any WorkspaceWindowing) -> (any AppWindow)? {
        entries.first { $0.model === model }?.window
    }

    /// A window let go of the file at `url`; others showing that it's open elsewhere can open it now.
    package func sessionReleased(at url: URL) {
        models.forEach { $0.fileReleased(at: url) }
    }

    /// Brings `model`'s window forward.
    package func focus(_ model: any WorkspaceWindowing) {
        window(of: model)?.bringForward()
    }

    private func prune() {
        entries.removeAll { $0.model == nil }
    }
}
