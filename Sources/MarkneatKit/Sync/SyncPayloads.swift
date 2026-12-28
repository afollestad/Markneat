import CryptoKit
import Foundation

/// The fields each record type carries as its payload, and the schema version they're written at.
///
/// Field names are permanent: another Mac running an older Markneat reads them. Bump `schemaVersion` whenever a payload
/// gains or renames a key, other than a per-Mac setting's, or a synced setting gains a value, so an older Mac holds the
/// zone or the settings back (`SyncBaseStore.State.deferred`) instead of writing it back without the field, or with the
/// value's default.
enum SyncPayloads {
    /// Bump it past `sharedSchemaVersion`, and `SyncBaseStore.version` with it: a Mac that reads shares takes 3.
    static let schemaVersion = 2
    /// What a record in a share is written at, so a Mac that can't keep its share's parent holds back only the
    /// workspaces holding one, rather than sending its files again outside the share.
    static let sharedSchemaVersion = 3

    struct Workspace: Codable, Equatable {
        var name: String
    }

    struct Folder: Codable, Equatable {
        /// Relative to the workspace's folder, `/`-separated.
        var path: String
    }

    struct File: Codable, Equatable {
        var path: String
        /// `SyncDigest` of the content.
        var digest: String
        var size: Int
        /// The Mac that last changed it, for naming a conflict copy of its version.
        var editedOn: String?
        /// The digest of the version this one supersedes, as the sending Mac last agreed it: the one it was changed from, or
        /// the one it was kept over in a conflict. A Mac that agreed that version and changed nothing since takes this one
        /// without a base of its own (`WorkspaceSync.applyOverLocal`).
        var basedOn: String?
        /// The digest a Mac last agreed before it forgot the zone and sent this record from that copy again, carried
        /// through every version since, so a Mac whose copy is that version and unchanged takes any of them.
        var origin: String?
        /// When a shared file took its path, carried by each version after the one that moved it there, which leaves it
        /// out (`SyncBaseStore.Base.placedAt`).
        var placedAt: Date?
        /// The share a note is in, or was in last, by which a device that never saw it knows others may have changed the note
        /// (`SyncBaseStore.Base.lastShare`).
        var lastShare: String?
    }

    struct Tombstone: Codable, Equatable {
        var name: String
    }

    /// Where a note another person shares sits in this account's workspaces.
    struct Placement: Codable, Equatable {
        /// The note, as its owner's database names it (`SyncZone.shared`).
        var owner: String
        var zone: String
        var root: String
        var workspace: String
        /// The folder the note and its media go in, relative to the workspace's, `/`-separated; empty for its top.
        var folder: String

        /// The note it places, or `nil` for one naming none Markneat shares.
        var rootID: SyncRecordID? {
            SyncZone(name: zone, sharedBy: owner).map { SyncRecordID(zone: $0, name: root) }
        }

        /// What it says, or `nil` for a workspace or folder Markneat never names.
        var placement: SharePlacement? {
            guard let id = SyncZone(name: SyncZone.workspacePrefix + workspace)?.workspace,
                  folder.isEmpty || SyncFileWriter.isValidPath(folder) else {
                return nil
            }
            return SharePlacement(workspace: id, folder: folder)
        }
    }

    /// A pinned note, in a workspace's own zone or, placed in one, another person's.
    struct Pin: Codable, Equatable {
        /// The note's owner (`SyncZone.shared`); `nil` for one in this account's zone.
        var owner: String?
        var zone: String
        var file: String

        init(_ file: SyncRecordID) {
            owner = file.zone.owner
            zone = file.zone.name
            self.file = file.name
        }

        /// The note, or `nil` for one naming none Markneat syncs.
        var fileID: SyncRecordID? {
            let zone = owner.map { SyncZone(name: zone, sharedBy: $0) } ?? SyncZone(name: zone)
            guard let zone, zone != .library, !file.isEmpty else {
                return nil
            }
            return SyncRecordID(zone: zone, name: file)
        }
    }

    static func encode(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(value)) ?? Data("{}".utf8)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }

    /// The settings every Mac shares, as the record carries them: per-Mac fields are left at their defaults and unstamped,
    /// so changing one sends nothing.
    static func settings(_ settings: AppSettings) -> Data {
        encode(settings.sharedOnly())
    }

    /// A settings record's digest, as this build would write what it says: digesting the bytes as sent would count a
    /// per-Mac key one version writes and another lacks as a change, and two such Macs would send settings back and forth.
    static func settingsDigest(of payload: Data) -> String {
        SyncDigest.of(decode(AppSettings.self, from: payload).map(settings) ?? payload)
    }
}

/// Content digests: SHA-256, in hex.
enum SyncDigest {
    static func of(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The file's digest, read a chunk at a time; `nil` when it can't be read.
    static func ofFile(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 1 << 20)
            } catch {
                return nil
            }
            // `nil` or empty at the end of the file.
            guard let chunk, !chunk.isEmpty else {
                break
            }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
