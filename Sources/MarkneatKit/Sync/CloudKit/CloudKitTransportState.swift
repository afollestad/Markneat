import CloudKit
import Foundation

/// What the CloudKit transport keeps between launches, as the one blob sync stores for it
/// (`SyncTransportDelegate.transport(didUpdateState:)`): the engine's state, and the server check's own change tokens
/// (`CloudKitServerCheck`), which the engine's opaque state can't lend it.
struct CloudKitTransportState: Codable, Equatable {
    /// Required, so the engine's state alone, as builds before the check wrote it, never reads as this.
    private var format = 1
    /// The engine's `CKSyncEngine.State.Serialization`, JSON-encoded; `nil` to start the engine from nothing.
    var engine: Data?
    /// The check's database change token, archived; `nil` until it first looks.
    var database: Data?
    /// The check's change token for each zone, archived, by `SyncZone.storageKey`.
    var zones: [String: Data] = [:]
    /// Zones found deleted and made again since a fetch last looked, by `SyncZone.storageKey`: no fetch delivers one but
    /// a whole fetch, which settles what this Mac knew of the old zone against the new one; any other read of it, after a
    /// relaunch too, would apply the new zone's records over the old one's.
    var remade: Set<String> = []

    /// `remade` as zones.
    var heldZones: Set<SyncZone> {
        Set(remade.compactMap(SyncZone.init(storageKey:)))
    }

    init(engine: Data? = nil) {
        self.engine = engine
    }

    /// `data` as sync stored it: this, or the engine's state alone; nothing when there's none.
    init(stored data: Data?) {
        guard let data else {
            self.init()
            return
        }
        if let state = try? JSONDecoder().decode(Self.self, from: data) {
            self = state
        } else {
            self.init(engine: data)
        }
    }

    var stored: Data? {
        try? JSONEncoder().encode(self)
    }

    /// Whether the check has a starting point, so its tokens say where it left off.
    var hasChecked: Bool {
        database != nil
    }

    /// Forgets where the check left off, so it starts over from a fresh look (`CloudKitServerCheck.baseline`).
    mutating func forgetCheck() {
        database = nil
        zones = [:]
    }

    static func archive(_ token: CKServerChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    static func token(_ data: Data?) -> CKServerChangeToken? {
        data.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
    }
}
