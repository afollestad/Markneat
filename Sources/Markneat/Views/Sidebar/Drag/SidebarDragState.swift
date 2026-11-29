import CoreGraphics
import Foundation

/// A sidebar drag's lifecycle, after Reqling's: a session from the moment a row's drag passes its threshold until the
/// mouse comes up, and after Escape a latch that holds until then too, so that release clicks nothing beneath it.
enum SidebarDragState: Equatable {
    case idle
    case active(SidebarDragSession)
    case cancelledUntilMouseUp(UUID)
    /// The session left the list, and AppKit runs it from there (`SidebarDragController.handOff()`) until it ends; no
    /// row clicks or starts a drag meanwhile, and its row stays faded.
    case handedOff(SidebarDragSession)

    var session: SidebarDragSession? {
        if case .active(let session) = self {
            return session
        }
        return nil
    }
}

/// One drag of the item at `source`, a path from the workspace's root. The pointer and the drop frozen at mouse-up live
/// in a reference, so moving the pointer publishes nothing: every row observes the state, which may only change as a
/// drag starts and ends.
struct SidebarDragSession: Equatable {
    let id: UUID
    let source: String
    private let context = Context()

    init(id: UUID = UUID(), source: String, location: CGPoint? = nil) {
        self.id = id
        self.source = source
        context.location = location
    }

    /// The pointer in the window's coordinates, once the event monitor has seen it.
    var location: CGPoint? {
        get { context.location }
        nonmutating set {
            context.location = newValue
            guard let newValue else {
                return
            }
            if let start = context.start {
                context.furthest = max(context.furthest, hypot(newValue.x - start.x, newValue.y - start.y))
            } else {
                context.start = newValue
            }
        }
    }

    /// How far the pointer has been from where the monitor first saw it, however it came back.
    var furthest: CGFloat {
        context.furthest
    }

    /// Whether the drop was frozen, which happens once: at the mouse-up the monitor sees, or as the drag finishes.
    var isFrozen: Bool {
        context.isFrozen
    }

    var frozenCandidate: SidebarDropCandidate? {
        context.frozenCandidate
    }

    /// Whether Option was down as the drop froze, which copies instead of moving.
    var copies: Bool {
        context.copies
    }

    func freeze(_ candidate: SidebarDropCandidate?, copying: Bool) {
        guard !context.isFrozen else {
            return
        }
        context.isFrozen = true
        context.frozenCandidate = candidate
        context.copies = copying
    }

    /// Whether `path` is the dragged item or inside it: the rows that fade and take no drop.
    func isDragged(_ path: String) -> Bool {
        path == source || path.hasPrefix(source + "/")
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.source == rhs.source
    }

    private final class Context {
        var location: CGPoint?
        var start: CGPoint?
        var furthest: CGFloat = 0
        var isFrozen = false
        var frozenCandidate: SidebarDropCandidate?
        var copies = false
    }
}
