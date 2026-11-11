import AppKit
import MarkneatKit

/// The workspace windows open now: which model shows which workspace, and the `NSWindow` each is in, so the router can
/// bring one forward and a window can point at the one holding a file.
@MainActor
final class WindowDirectory {
    private struct Entry {
        weak var model: WorkspaceWindowModel?
        weak var window: NSWindow?
    }

    private var entries: [Entry] = []

    var models: [WorkspaceWindowModel] {
        entries.compactMap(\.model)
    }

    func register(_ model: WorkspaceWindowModel) {
        prune()
        if !entries.contains(where: { $0.model === model }) {
            entries.append(Entry(model: model, window: nil))
        }
    }

    func unregister(_ model: WorkspaceWindowModel) {
        entries.removeAll { $0.model == nil || $0.model === model }
    }

    /// Records the window `model` shows in, which can be known before the model registers as its view appears.
    func attach(_ window: NSWindow, to model: WorkspaceWindowModel) {
        prune()
        if let index = entries.firstIndex(where: { $0.model === model }) {
            entries[index].window = window
        } else {
            entries.append(Entry(model: model, window: window))
        }
    }

    func model(for workspace: WorkspaceRef) -> WorkspaceWindowModel? {
        models.first { $0.workspace == workspace }
    }

    func model(owning owner: SessionOwner) -> WorkspaceWindowModel? {
        models.first { $0.owner == owner }
    }

    func window(of model: WorkspaceWindowModel) -> NSWindow? {
        entries.first { $0.model === model }?.window
    }

    /// A window let go of the file at `url`; others showing that it's open elsewhere can open it now.
    func sessionReleased(at url: URL) {
        models.forEach { $0.fileReleased(at: url) }
    }

    /// Brings `model`'s window forward.
    func focus(_ model: WorkspaceWindowModel) {
        window(of: model)?.makeKeyAndOrderFront(nil)
    }

    private func prune() {
        entries.removeAll { $0.model == nil }
    }
}
