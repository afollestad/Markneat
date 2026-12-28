import Foundation
import MarkneatKit

/// The workspace windows open now, or still closing: which model shows which workspace, and the window each is in, so the
/// router can bring one forward and a window can point at the one holding a file.
@MainActor
package final class WindowDirectory {
    private struct Entry {
        weak var model: (any WorkspaceWindowing)?
        weak var window: (any AppWindow)?
        var isClosing = false
    }

    private var entries: [Entry] = []

    /// Every window, one still closing included, which quitting and locking wait for.
    package var models: [any WorkspaceWindowing] {
        entries.compactMap(\.model)
    }

    /// The windows someone can still see and use.
    package var openModels: [any WorkspaceWindowing] {
        entries.filter { !$0.isClosing }.compactMap(\.model)
    }

    package func register(_ model: any WorkspaceWindowing) {
        prune()
        if let index = entries.firstIndex(where: { $0.model === model }) {
            entries[index].isClosing = false
        } else {
            entries.append(Entry(model: model, window: nil))
        }
    }

    /// `model`'s window is gone, but a file operation it had under way may not be done: it stays registered until
    /// `unregister(_:)`, while its workspace opens in a new window.
    package func beginClosing(_ model: any WorkspaceWindowing) {
        if let index = entries.firstIndex(where: { $0.model === model }) {
            entries[index].isClosing = true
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

    /// The window that shows `workspace`, never one still closing.
    package func model(for workspace: WorkspaceRef) -> (any WorkspaceWindowing)? {
        openModels.first { $0.workspace == workspace }
    }

    /// Every window on `workspace`, those still closing included.
    package func models(for workspace: WorkspaceRef) -> [any WorkspaceWindowing] {
        models.filter { $0.workspace == workspace }
    }

    /// The windows on `workspace` still closing, beside the one that may show it already.
    package func closingModels(for workspace: WorkspaceRef) -> [any WorkspaceWindowing] {
        entries.filter(\.isClosing).compactMap(\.model).filter { $0.workspace == workspace }
    }

    /// The window that holds `owner`'s files, one still closing included.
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
