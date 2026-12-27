import Synchronization

/// The keys unlocked now, in memory only. File reads on any thread ask it.
public final class NoteKeyring: Sendable {
    private struct State {
        var keys: [NoteKeyParameters: NoteKey] = [:]
        var isClosing = false
    }

    private let state = Mutex(State())

    public init() {}

    package convenience init(_ keys: [NoteKey]) {
        self.init()
        keys.forEach(add)
    }

    public func key(for parameters: NoteKeyParameters) -> NoteKey? {
        state.withLock { $0.keys[parameters] }
    }

    public func add(_ key: NoteKey) {
        state.withLock { $0.keys[key.parameters] = key }
    }

    public var isEmpty: Bool {
        state.withLock(\.keys.isEmpty)
    }

    package var all: [NoteKey] {
        state.withLock { Array($0.keys.values) }
    }

    public func removeAll() {
        state.withLock { $0 = State() }
    }

    /// Whether the keys are about to go, once what a relock waits for ends: what they open still saves, but doesn't show.
    package var isClosing: Bool {
        state.withLock(\.isClosing)
    }

    func beginClosing() {
        state.withLock { $0.isClosing = !$0.keys.isEmpty }
    }
}
