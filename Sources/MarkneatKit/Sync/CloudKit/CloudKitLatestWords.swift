import Foundation

/// The latest word on each record of a fetch: a change or a deletion, replacing any earlier word on it, in the order last
/// said. A zone read from the start can name tens of thousands of records, so replacing an earlier word never searches.
struct CloudKitLatestWords<Value> {
    private var words: [SyncRecordID: (order: Int, value: Value?)] = [:]
    private var said = 0

    var isEmpty: Bool {
        words.isEmpty
    }

    /// Says `value` changed, returning what it replaces, should that be a change.
    @discardableResult
    mutating func change(_ id: SyncRecordID, to value: Value) -> Value? {
        say(id, value)
    }

    /// Says `id` was deleted, returning what it replaces, should that be a change.
    @discardableResult
    mutating func delete(_ id: SyncRecordID) -> Value? {
        say(id, nil)
    }

    /// What changed, in the order last said.
    var changed: [Value] {
        words.values.filter { $0.value != nil }.sorted { $0.order < $1.order }.compactMap(\.value)
    }

    /// What was deleted, in the order last said.
    var deleted: [SyncRecordID] {
        words.filter { $0.value.value == nil }.sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    private mutating func say(_ id: SyncRecordID, _ value: Value?) -> Value? {
        said += 1
        return words.updateValue((said, value), forKey: id)?.value ?? nil
    }
}

extension CloudKitLatestWords: Sendable where Value: Sendable {}
