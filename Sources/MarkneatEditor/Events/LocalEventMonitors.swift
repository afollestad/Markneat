import AppKit

/// Every local event monitor Markneat installs, in the app or the editor, goes through here (the `local_event_monitor`
/// lint rule), so a locked demo (`scripts/desktop/screenshots.sh`) can turn them all off at once. AppKit runs local
/// monitors in no documented order, so a monitor that drops keys can't promise to run before one that acts on them.
public enum LocalEventMonitors {
    /// While set, the monitors installed here see no events at all, keys or clicks, and every key press is dropped. Text
    /// views draw no caret then either: its blink would land differently in each of a scene's captures.
    public private(set) static var isLocked = false
    private static var lockMonitor: Any?

    /// Runs `handler` for events matching `mask`; it returns whether it consumed the event, which then goes no further.
    /// Remove the returned monitor with `NSEvent.removeMonitor(_:)`.
    public static func add(matching mask: NSEvent.EventTypeMask, handler: @escaping @MainActor (NSEvent) -> Bool) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            // Local monitors run on the main thread.
            let consumed = MainActor.assumeIsolated {
                !isLocked && handler(event)
            }
            return consumed ? nil : event
        }
    }

    #if DEBUG
    /// Drops every key press, before any view or menu sees it, and turns off every monitor installed here, for the rest
    /// of the process: there's no undoing it, so a test that calls it breaks every later one that types.
    public static func lock() {
        guard lockMonitor == nil else {
            return
        }
        isLocked = true
        lockMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { _ in nil }
    }
    #endif
}
