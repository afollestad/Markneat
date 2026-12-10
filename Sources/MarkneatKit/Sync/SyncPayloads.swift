import CryptoKit
import Foundation

/// The fields each record type carries as its payload, and the schema version they're written at.
///
/// Field names are permanent: another Mac running an older Markneat reads them. Bump `schemaVersion` whenever a payload
/// gains or renames a key, or a synced setting gains a value, so an older Mac holds the zone or the settings back
/// (`SyncBaseStore.State.deferred`) instead of writing it back without the field, or with the value's default.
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
    }

    struct Tombstone: Codable, Equatable {
        var name: String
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
