import AppKit

/// What a sidebar drag reads from outside the app: the clock it pauses on, and the hardware state its watch polls and
/// its drop and row clicks read. Injected, so a test drives a drag with synthesized events without the real mouse
/// button, which is up, ending it, or a held key changing what a drag or click does.
struct SidebarDragSystem: Sendable {
    var sleep: @Sendable (Duration) async throws -> Void
    var isEscapePressed: @MainActor @Sendable () -> Bool
    var isPointerDown: @MainActor @Sendable () -> Bool
    /// Whether Option is down, which makes a drop copy rather than move, as in Finder.
    var isOptionPressed: @MainActor @Sendable () -> Bool
    var isControlPressed: @MainActor @Sendable () -> Bool

    static let live = SidebarDragSystem(
        sleep: { try await Task.sleep(for: $0) },
        isEscapePressed: { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(SidebarDragKeyCode.escape)) },
        isPointerDown: { CGEventSource.buttonState(.combinedSessionState, button: .left) },
        isOptionPressed: { NSEvent.modifierFlags.contains(.option) },
        isControlPressed: { NSEvent.modifierFlags.contains(.control) }
    )
}

enum SidebarDragKeyCode {
    static let escape: UInt16 = 53
    /// Keys a drag swallows, which would otherwise rename, trash, or move the selection underneath it.
    static let suppressedDuringDrag: Set<UInt16> = [
        36, // Return
        51, // Delete
        76, // Keypad Enter
        117, // Forward Delete
        123, // Left Arrow
        124, // Right Arrow
        125, // Down Arrow
        126 // Up Arrow
    ]
}
