import Foundation

/// The `StoredJSON` a store keeps in memory. While it can't be read (`StoredJSON.read()`), nothing is saved over it.
@MainActor
final class StateFile<Value: Codable> {
    /// Whether the file is there but couldn't be read yet.
    private(set) var isUnread = false
    private let file: StoredJSON<Value>

    var url: URL {
        file.url
    }

    init(url: URL) {
        file = StoredJSON(url: url)
    }

    func load() -> Value? {
        do {
            let value = try file.read()
            isUnread = false
            return value
        } catch {
            isUnread = true
            return nil
        }
    }

    /// Tries an unread file again, giving `take` what it holds once it reads.
    func readAgain(_ take: (Value?) -> Void) {
        guard isUnread else {
            return
        }
        let value = load()
        if !isUnread {
            take(value)
        }
    }

    func save(_ value: Value) throws {
        guard !isUnread else {
            throw CocoaError(.fileReadUnknown)
        }
        try file.save(value)
    }
}
