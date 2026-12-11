import Foundation

/// A change a `WorkspaceChangeMonitor` saw inside a watched workspace.
public struct WorkspaceFileEvent: Hashable, Sendable {
    public struct Flags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt32

        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        public static let created = Flags(rawValue: 1 << 0)
        public static let removed = Flags(rawValue: 1 << 1)
        public static let renamed = Flags(rawValue: 1 << 2)
        public static let modified = Flags(rawValue: 1 << 3)
        public static let isDirectory = Flags(rawValue: 1 << 4)
        /// Events were coalesced or dropped: everything under `path` may have changed.
        public static let mustRescan = Flags(rawValue: 1 << 5)
        /// The watched folder itself, or a folder above it, moved or went away.
        public static let rootChanged = Flags(rawValue: 1 << 6)
    }

    /// The changed item's real path (`FileTreeLister.realPath(of:)`).
    public let path: String
    public let flags: Flags

    public init(path: String, flags: Flags) {
        self.path = path
        self.flags = flags
    }

    /// Whether the event can add, remove, or rename a folder's entries, rather than only change a file's content.
    public var changesListing: Bool {
        !flags.isDisjoint(with: [.created, .removed, .renamed, .mustRescan, .rootChanged])
    }
}

/// Watches a workspace folder for changes made outside Markneat, such as a `git pull` or another editor.
public protocol WorkspaceChangeMonitor: AnyObject {
    func stop()
    /// Stops listening while the app is in the background.
    func suspend()
    /// Listens again, reporting a rescan of everything, since what changed meanwhile went unheard.
    func resume()
}

extension WorkspaceChangeMonitor {
    public func suspend() {}

    public func resume() {}
}

/// Creates a monitor that delivers batches of events on the main actor; returns `nil` when watching is unavailable.
public typealias WorkspaceChangeMonitorFactory =
    @MainActor (URL, @escaping @MainActor ([WorkspaceFileEvent]) -> Void) -> (any WorkspaceChangeMonitor)?
