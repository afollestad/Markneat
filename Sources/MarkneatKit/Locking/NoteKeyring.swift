import Synchronization

/// The keys unlocked now, in memory only. File reads on any thread ask it.
public final class NoteKeyring: Sendable {
    private let keys = Mutex<[NoteKeyParameters: NoteKey]>([:])

    public init() {}

    package convenience init(_ keys: [NoteKey]) {
        self.init()
        keys.forEach(add)
    }

    public func key(for parameters: NoteKeyParameters) -> NoteKey? {
        keys.withLock { $0[parameters] }
    }

    public func add(_ key: NoteKey) {
        keys.withLock { $0[key.parameters] = key }
    }

    public var isEmpty: Bool {
        keys.withLock(\.isEmpty)
    }

    package var all: [NoteKey] {
        keys.withLock { Array($0.values) }
    }

    public func removeAll() {
        keys.withLock { $0.removeAll() }
    }
}
