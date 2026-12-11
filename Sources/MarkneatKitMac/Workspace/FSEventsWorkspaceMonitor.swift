import CoreServices
import Foundation
import MarkneatKit

/// An FSEvents stream over a workspace folder, with per-file events coalesced over `latency`.
///
/// Markneat's own saves show up here too; consumers compare what changed (a `FileTree` relists only folders whose
/// entries could have changed, a `DocumentSession` compares content digests) rather than trusting the event's source.
public final class FSEventsWorkspaceMonitor: WorkspaceChangeMonitor {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.afollestad.markneat.workspace-monitor")

    public static let factory: WorkspaceChangeMonitorFactory = { url, onChange in
        FSEventsWorkspaceMonitor(url: url, latency: 0.3, onChange: onChange)
    }

    public init?(url: URL, latency: TimeInterval, onChange: @escaping @MainActor ([WorkspaceFileEvent]) -> Void) {
        let handler = Unmanaged.passRetained(Handler(onChange: onChange))
        var context = FSEventStreamContext(
            version: 0,
            info: handler.toOpaque(),
            retain: nil,
            release: { info in
                if let info {
                    Unmanaged<Handler>.fromOpaque(info).release()
                }
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            // `kFSEventStreamCreateFlagUseCFTypes` makes `paths` a CFArray of CFStrings.
            guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else {
                return
            }
            let events = (0..<min(count, paths.count)).map { index in
                WorkspaceFileEvent(path: paths[index], flags: Handler.flags(from: flags[index]))
            }
            Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue().fire(events)
        }
        let createFlags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(createFlags)
        ) else {
            // The stream never took ownership of the context, so its release callback won't balance the retain.
            handler.release()
            return nil
        }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    deinit {
        stop()
    }

    public func stop() {
        guard let stream else {
            return
        }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private final class Handler: Sendable {
        let onChange: @MainActor ([WorkspaceFileEvent]) -> Void

        init(onChange: @escaping @MainActor ([WorkspaceFileEvent]) -> Void) {
            self.onChange = onChange
        }

        func fire(_ events: [WorkspaceFileEvent]) {
            Task { @MainActor [onChange] in
                onChange(events)
            }
        }

        static func flags(from raw: FSEventStreamEventFlags) -> WorkspaceFileEvent.Flags {
            let mapping: [(Int, WorkspaceFileEvent.Flags)] = [
                (kFSEventStreamEventFlagItemCreated, .created),
                (kFSEventStreamEventFlagItemRemoved, .removed),
                (kFSEventStreamEventFlagItemRenamed, .renamed),
                (kFSEventStreamEventFlagItemModified, .modified),
                (kFSEventStreamEventFlagItemIsDir, .isDirectory),
                (kFSEventStreamEventFlagMustScanSubDirs, .mustRescan),
                (kFSEventStreamEventFlagUserDropped, .mustRescan),
                (kFSEventStreamEventFlagKernelDropped, .mustRescan),
                (kFSEventStreamEventFlagRootChanged, .rootChanged)
            ]
            var flags: WorkspaceFileEvent.Flags = []
            for (bit, flag) in mapping where raw & FSEventStreamEventFlags(bit) != 0 {
                flags.insert(flag)
            }
            return flags
        }
    }
}
