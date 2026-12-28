import Foundation

/// The images a trashed note takes along (`TrashedItem.companions`), and putting them back beside it.
extension FileOperations {
    /// Of `companions`, those below `note`'s folder, each with its path from there.
    static func paths(of companions: [URL], besides note: URL) -> [(url: URL, path: String)] {
        let folder = note.deletingLastPathComponent()
        return companions.compactMap { companion in
            let path = AssetAwareMover.relativePath(of: companion, from: folder)
            return path.hasPrefix("../") || path == "." ? nil : (companion, path)
        }
    }

    /// Removes the folders below `folder` that `companions`, gone, leave empty, innermost first, but those in `kept`
    /// (canonical paths).
    static func removeEmptiedFolders(of companions: [URL], below folder: URL, keeping kept: Set<String> = []) {
        let top = folder.standardizedFileURL.path
        var folders: Set<String> = []
        for companion in companions {
            var current = companion.deletingLastPathComponent().standardizedFileURL
            while current.path.hasPrefix(top + "/") {
                folders.insert(current.path)
                current = current.deletingLastPathComponent()
            }
        }
        for path in folders.sorted(by: { $0.count > $1.count }) {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            guard !kept.contains(folder.canonicalFilePath) else {
                continue
            }
            CoordinatedFiles.removeIfEmpty(folder)
        }
    }

    /// Puts each of `companions` back at its path from `note`'s folder, making the folders it needs. One whose place is
    /// taken lands numbered (`photo-2.png`) with the note's links to it rewritten, or stays when not `numbering`; one
    /// gone from the Trash, or another file there now, stays. A place in `reserved` counts as taken.
    static func putBack(
        _ companions: [String: TrashedItem], beside note: URL, numbering: Bool = true, reserved: LinkedNames?, keys: NoteKeyring?
    ) -> RestoredItem {
        let folder = note.deletingLastPathComponent()
        var landed: [URL] = []
        var numbered: [String: URL] = [:]
        for (path, trashed) in companions.sorted(by: { $0.key < $1.key }) {
            guard FileNames.exists(trashed.url), trashed.identity?.isSame(as: FileIdentity(of: trashed.url)) != false else {
                continue
            }
            let preferred = folder.appendingPathComponent(path).standardizedFileURL
            let landing = free(preferred, reserved)
            guard numbering || landing == preferred else {
                continue
            }
            try? CoordinatedFiles.makeFolder(landing.deletingLastPathComponent())
            guard (try? CoordinatedFiles.move(trashed.url, to: landing)) != nil else {
                continue
            }
            landed.append(landing)
            if landing != preferred {
                numbered[preferred.path.lowercased()] = landing
            }
        }
        return RestoredItem(url: note, companions: landed, isRewritten: numbered.isEmpty || rewrite(note, toward: numbered, keys: keys))
    }

    /// `preferred`, or the first `name-2.png`-style name beside it that nothing holds and `reserved` lacks: `FileNames.unique`'s `name 2.png`
    /// would need escaping in a link.
    private static func free(_ preferred: URL, _ reserved: LinkedNames?) -> URL {
        let stem = preferred.deletingPathExtension().lastPathComponent
        let suffix = preferred.pathExtension.isEmpty ? "" : "." + preferred.pathExtension
        var candidate = preferred
        var counter = 2
        while FileNames.isTaken(candidate, excluding: nil) || reserved?.reserves(candidate) == true {
            candidate = preferred.deletingLastPathComponent().appendingPathComponent("\(stem)-\(counter)\(suffix)")
            counter += 1
        }
        return candidate
    }

    /// Rewrites `note`'s links to each place in `numbered` (lowercased, as a case-insensitive volume reads them) toward
    /// where its image landed instead; whether every one was. Only over what it read, so a change made since stays.
    private static func rewrite(_ note: URL, toward numbered: [String: URL], keys: NoteKeyring?) -> Bool {
        let folder = note.deletingLastPathComponent()
        guard (try? note.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max <= AssetAwareMover.maxRewrittenFileSize,
              let file = try? MarkdownFileStore.read(note, keys: keys), file.readOnlyReason == nil else {
            return false
        }
        let rewrite = MarkdownReferences.rewrite(file.source.bytes) { destination in
            guard let image = AssetAwareMover.localFile(destination, in: folder), let landing = numbered[image.path.lowercased()] else {
                return nil
            }
            let suffix = AssetAwareMover.splitPath(destination.trimmingCharacters(in: .whitespaces)).suffix
            return AssetAwareMover.encoded(AssetAwareMover.relativePath(of: landing, from: folder)) + suffix
        }
        guard rewrite.isChanged else {
            return rewrite.skipped.isEmpty
        }
        let written = try? MarkdownFileStore.write(rewrite.bytes, as: file.form, to: note, expecting: LinkFollower.expectation(for: file))
        return written != nil && rewrite.skipped.isEmpty
    }
}

/// An item put back from the Trash, with the images that went with it (`TrashedItem.companions`).
public struct RestoredItem: Sendable, Equatable {
    public let url: URL
    /// Where each image went back to.
    public let companions: [URL]
    /// Whether the note's links lead to its images still, which a taken place numbers: `false` when Markneat couldn't
    /// rewrite them safely.
    public let isRewritten: Bool
}
