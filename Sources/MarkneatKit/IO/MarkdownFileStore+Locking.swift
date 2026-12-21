import Foundation

/// Locked notes, whose files hold a `LockedNoteEnvelope` in place of their text.
extension MarkdownFileStore {
    /// Seals the note at `url` with `key`, its bytes as they are, so removing the lock gives back the same file. One
    /// locked already is left as it is. Blocks as `write` does, and has an open session save its edits first.
    public static func lock(_ url: URL, with key: NoteKey) throws {
        try convert(url) { data in
            guard !LockedNoteEnvelope.isLocked(data) else {
                return nil
            }
            // Throws for what isn't a note: sealed, a binary file could never be shown to be one.
            _ = try TextDecoder.decode(data)
            let sealed = try LockedNoteEnvelope.seal(data, with: key)
            // The only copy left once it's written, so it must open.
            guard try LockedNoteEnvelope.open(sealed, with: key) == data else {
                throw NoteLockError.cannotOpen
            }
            return sealed
        }
    }

    /// Writes the note at `url` back as it was before it was locked, with the edits made since. Throws
    /// `MarkdownFileError.locked` when `keys` lacks its key; a plain note is left as it is.
    public static func removeLock(_ url: URL, keys: NoteKeyring) throws {
        try convert(url) { data in
            let (contents, key) = try opened(data, with: keys)
            return key == nil ? nil : contents
        }
    }

    /// `data`, a file's bytes, with a locked note's envelope opened, and the key that opened it.
    static func opened(_ data: Data, with keys: NoteKeyring?) throws -> (contents: Data, key: NoteKey?) {
        guard LockedNoteEnvelope.isLocked(data) else {
            return (data, nil)
        }
        guard let key = keys?.key(for: try LockedNoteEnvelope.parameters(of: data)) else {
            throw MarkdownFileError.locked
        }
        return (try LockedNoteEnvelope.open(data, with: key), key)
    }

    /// Whether the file at `url` is a locked note's; `false` when there's none to read.
    static func isLocked(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: LockedNoteEnvelope.detectionLength)).map(LockedNoteEnvelope.isLocked) ?? false
    }

    /// Whether the file at `url` is a locked note's that `keys` can't open.
    static func isLocked(_ url: URL, to keys: NoteKeyring?) -> Bool {
        guard isLocked(url), let data = try? Data(contentsOf: url) else {
            return false
        }
        return (try? opened(data, with: keys)) == nil
    }

    /// Replaces the file's bytes with what `change` makes of them (`nil` for nothing), again when a writer that doesn't
    /// coordinate changed them meanwhile.
    private static func convert(_ url: URL, _ change: (Data) throws -> Data?) throws {
        // `.forMerging` has presenters save first, which `.forReplacing` doesn't: edits made to the old form are kept.
        try coordinatedWrite(url, options: .forMerging) { writeURL in
            for _ in 0..<rewriteAttempts {
                let (data, stamp) = try stableContents(of: writeURL) { try Data(contentsOf: $0) }
                guard let changed = try change(data) else {
                    return
                }
                // Replacing a file doesn't need permission to write it.
                guard FileManager.default.isWritableFile(atPath: writeURL.path) else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                if FileStamp.of(writeURL) == stamp {
                    _ = try replaceContents(of: writeURL, with: changed)
                    return
                }
            }
            throw MarkdownFileError.changedOnDisk
        }
    }
}
