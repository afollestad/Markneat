import CryptoKit
import Foundation

/// Points the links of a workspace's other notes at an item that moved or was renamed in it, so they lead where they
/// did: every link, image, reference definition, and HTML tag whose destination, as written in whatever spelling, led to
/// the item or into it, a folder (`MarkdownReferences.rewrite`, whose re-parse check keeps each note reading the same).
///
/// The notes the item carried are its own to rewrite (`AssetAwareMover`). Each note is written only over what was read
/// for it, so a change made meanwhile is read again and rewritten; an open session with unsaved edits merges the rewrite
/// into them (`RewriteExpectations`). Blocks while it reads and writes, so call it off the main actor.
public enum LinkFollower {
    /// A note whose links were rewritten, as it was written: undoing checks it's unchanged, then puts them back.
    public struct FollowedNote: Sendable, Equatable {
        public let url: URL
        let digest: Data
        let reversal: MarkdownReferences.Reversal
        /// The wiki links' targets the reversal puts back, by name (`MarkdownReferences.Rewrite.wikiTargets`).
        var wikiTargets: [String] = []
        /// What its follow found of its wiki links, which an undo's follow back leaves as it found them.
        var history = WikiHistory()
    }

    /// What a follow found of a note's wiki links by name, so a later follow of the same item undoes or carries on only
    /// what this one did: the next name an auto-named note takes (`follow(…leaving:)`), or an undo's follow back.
    public struct WikiHistory: Sendable, Equatable {
        /// Targets that led elsewhere and lead to the item now, alone or among others, or that may have led to it among
        /// others, left as they were: another file's, so a later follow of the item leaves them as written, while the note
        /// reads them, saying them where they may lead amiss. Each with how many links the note read by it (look-alikes in
        /// code left out), so one written since, which may be the item's, is told apart.
        var taken: [String: Int] = [:]
        /// Targets it wrote, to lead to the item.
        var written: Set<String> = []

        var isEmpty: Bool {
            taken.isEmpty && written.isEmpty
        }
    }

    public struct Outcome: Sendable, Equatable {
        public var followed: [FollowedNote] = []
        /// Each note's `WikiHistory`, where it has one, for a later follow of the same item.
        public var histories: [URL: WikiHistory] = [:]
        /// Notes that still lead where the item was: one Markneat read but can't write back (read-only, or locked), or
        /// one with a link the re-parse check refused; with `reportingSkipped`, one it left unread too (`look`).
        public var unrewritten: [URL] = []

        public init() {}
    }

    /// How many times a note changed while it was rewritten is read and rewritten again before it's left as it is.
    static let attempts = 3

    /// In each of `notes`, rewrites each link that led to `old`, or into it, to lead to `new`. A move's notes at `new`,
    /// or inside it, are skipped (`carried`): the move rewrote its own; a rename's aren't, as one climbing out through
    /// `..` and back in by the old name needs the new. A note is read only when its text names `old`'s name or `new`'s
    /// (`mentionsName`). `reportingSkipped` for notes known to lead there (an undo's), so one left unread is reported.
    /// With the workspace's `root`, Obsidian's wiki links follow too, found by name in it (`LinkFollower+Wiki.swift`),
    /// each note's leaving what an earlier follow of the item, to `old`, found its name took (`histories`).
    public static func follow(
        from old: URL,
        to new: URL,
        in notes: [URL],
        carried: Bool = true,
        rewrites: RewriteExpectations?,
        reportingSkipped: Bool = false,
        root: URL? = nil,
        leaving histories: [URL: WikiHistory] = [:]
    ) -> Outcome {
        let move = Move(old: old, new: new, root: root)
        let notes = carried ? notes.filter { !move.isAtNew($0) } : notes
        return follow(move, in: notes, rewrites: rewrites, reportingSkipped: reportingSkipped, histories: histories)
    }

    /// `follow(from:to:in:…)`, for `move`, whose listing a caller may have read already, in each of `notes`.
    private static func follow(
        _ move: Move,
        in notes: [URL],
        rewrites: RewriteExpectations?,
        reportingSkipped: Bool,
        histories: [URL: WikiHistory]
    ) -> Outcome {
        var outcome = Outcome()
        // By path, however each URL spells it.
        let earlier = Dictionary(histories.map { ($0.key.standardizedFileURL.path, $0.value) }) { $1 }
        for note in notes {
            if !follow(note, move, rewrites: rewrites, earlier: earlier[note.standardizedFileURL.path], into: &outcome), reportingSkipped {
                outcome.unrewritten.append(note)
            }
        }
        return outcome
    }

    /// What undoing a follow did (`undoing`): the notes still leading to where the item was, and what its follow back
    /// found of the wiki links in notes changed since (`WikiHistory`), which a redo's follow leaves (`follow(…leaving:)`).
    public struct Undone: Sendable, Equatable {
        public var unrestored: [URL]
        public var histories: [URL: WikiHistory]

        public init(unrestored: [URL] = [], histories: [URL: WikiHistory] = [:]) {
            self.unrestored = unrestored
            self.histories = histories
        }
    }

    /// `histories` (`Outcome.histories`) with each note at or inside `old` found where it is once that moved to `new`,
    /// and none left for a note that was at `new` before: for a later follow of the item, once it moved again.
    public static func histories(_ histories: [URL: WikiHistory], movedFrom old: URL, to new: URL) -> [URL: WikiHistory] {
        let oldPath = old.standardizedFileURL.path
        let newPath = new.standardizedFileURL.path
        let inside = { (path: String, item: String) in path == item || path.hasPrefix(item + "/") }
        var moved: [URL: WikiHistory] = [:]
        for (url, history) in histories {
            let path = url.standardizedFileURL.path
            if inside(path, oldPath) {
                moved[path == oldPath ? new : new.appendingPathComponent(String(path.dropFirst(oldPath.count + 1)))] = history
            } else if !inside(path, newPath) {
                moved[url] = history
            }
        }
        return moved
    }

    /// `undoing`'s notes still leading to where the item was.
    @discardableResult
    public static func undo(_ followed: [FollowedNote], from old: URL, to new: URL, rewrites: RewriteExpectations?, root: URL? = nil) -> [URL] {
        undoing(followed, from: old, to: new, rewrites: rewrites, root: root).unrestored
    }

    /// Undoes `followed`, the notes a follow from `old` to `new` rewrote, once the item is back at `old`: a note as
    /// written goes back byte for byte; one changed since is followed back from `new` to `old`, its edits kept, and the
    /// wiki links the move took for the item left as they were (`WikiHistory`). Returns the notes still leading to `new`,
    /// and those put back by a wiki name another file took since, with what its follow back found (`Undone`).
    public static func undoing(
        _ followed: [FollowedNote],
        from old: URL,
        to new: URL,
        rewrites: RewriteExpectations?,
        root: URL? = nil
    ) -> Undone {
        var unrestored: [URL] = []
        var changed: [URL] = []
        var histories: [URL: WikiHistory] = [:]
        // The move undone, from where it went back to where it is, for what its wiki links' names lead to now.
        let undone = Move(old: new, new: old, root: root)
        for note in followed {
            // A renamed folder's own note went back with it.
            let url = returned(note.url, from: new, to: old)
            // One gone, or that can't be read without holding things up (evicted to iCloud, which a read would download), is
            // reported, not read.
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, WorkspaceSearcher.isReadable(info) else {
                unrestored.append(url)
                continue
            }
            guard let file = try? MarkdownFileStore.read(url), Data(SHA256.hash(data: file.source.bytes)) == note.digest else {
                changed.append(url)
                histories[url] = note.history
                continue
            }
            let bytes = note.reversal.undo(file.source.bytes)
            rewrites?.expect(rewriting: file.source.bytes, into: bytes)
            if (try? MarkdownFileStore.write(bytes, encoding: file.encoding, to: url, expecting: expectation(for: file))) == nil {
                changed.append(url)
                histories[url] = note.history
            } else if !note.wikiTargets.allSatisfy(undone.wikiLeadsToItem) {
                // A wiki link put back by name leads where it did only while its name still leads there alone: one a file
                // took since (a new note) is reported, as written before. Following it back by a path instead would pin
                // a place an earlier undo may leave.
                unrestored.append(url)
            }
        }
        let back = follow(undone, in: changed, rewrites: rewrites, reportingSkipped: true, histories: histories)
        unrestored += back.unrewritten
        return Undone(unrestored: unrestored, histories: back.histories)
    }

    /// Writes over `file` only as it was read, its text checked too where the volume's clock is coarse.
    static func expectation(for file: LoadedMarkdownFile) -> WriteExpectation {
        file.stamp.map { WriteExpectation.stamp($0, content: MarkdownFileStore.digest(ofText: file.source.bytes)) } ?? .anything
    }

    /// Where `url`, `new` or inside it, is once the item went back from `new` to `old`.
    private static func returned(_ url: URL, from new: URL, to old: URL) -> URL {
        let path = canonical(url)
        let newPath = canonical(new)
        if path == newPath {
            return old
        }
        return path.hasPrefix(newPath + "/") ? old.appendingPathComponent(String(path.dropFirst(newPath.count + 1))) : url
    }

    /// Follows `move` in `note`, leaving the wiki links an `earlier` follow of the item found it took; `false` when it was
    /// left unread though it may lead there (it can't be read, or is an alias), `true` once it's settled: rewritten,
    /// reported, gone, or not naming the item.
    private static func follow(
        _ note: URL,
        _ move: Move,
        rewrites: RewriteExpectations?,
        earlier: WikiHistory?,
        into outcome: inout Outcome
    ) -> Bool {
        let look = look(at: note, move)
        guard look == .read else {
            // One naming neither of the item's names (a taken link deleted since) holds nothing taken now.
            if look == .settled, earlier != nil {
                outcome.histories[note] = WikiHistory()
            }
            return look == .settled
        }
        let folder = note.deletingLastPathComponent()
        for _ in 0..<attempts {
            guard let file = try? MarkdownFileStore.read(note) else {
                return false
            }
            let parsed = MarkdownParser.parse(file.source)
            let (rewrite, history) = rewrite(file.source.bytes, parsed: parsed, in: folder, move, earlier: earlier)
            // One with an earlier history is as found now, though nothing's left of it.
            outcome.histories[note] = history.isEmpty && earlier == nil ? nil : history
            guard rewrite.isChanged else {
                if !rewrite.skipped.isEmpty {
                    outcome.unrewritten.append(note)
                }
                return true
            }
            guard file.readOnlyReason == nil else {
                outcome.unrewritten.append(note)
                return true
            }
            rewrites?.expect(rewriting: file.source.bytes, into: rewrite.bytes)
            do {
                try MarkdownFileStore.write(rewrite.bytes, encoding: file.encoding, to: note, expecting: expectation(for: file))
            } catch MarkdownFileError.changedOnDisk {
                // Saved meanwhile: what it holds now is read and rewritten again.
                continue
            } catch {
                outcome.unrewritten.append(note)
                return true
            }
            let digest = Data(SHA256.hash(data: rewrite.bytes))
            outcome.followed.append(
                FollowedNote(url: note, digest: digest, reversal: rewrite.reversal, wikiTargets: rewrite.wikiTargets, history: history)
            )
            if !rewrite.skipped.isEmpty {
                outcome.unrewritten.append(note)
            }
            return true
        }
        outcome.unrewritten.append(note)
        return true
    }

    /// `bytes`, a note's in `folder`, with `move` followed, and what it found of its wiki links: those an `earlier`
    /// follow found the item took stay as they were (another file's, or none's), and one it also wrote, which can't be
    /// told from them, is said.
    private static func rewrite(
        _ bytes: [UInt8],
        parsed: MarkdownDocument,
        in folder: URL,
        _ move: Move,
        earlier: WikiHistory?
    ) -> (MarkdownReferences.Rewrite, WikiHistory) {
        var history = WikiHistory()
        var proposed: [String: String] = [:]
        var carriedWritten: Set<String> = []
        // How many links the note reads by each target, look-alikes in code left out.
        let counts = move.wiki == nil ? [:] : Dictionary(
            MarkdownReferences.wikiTargetCounts(in: parsed).map { ($0.key.trimmingCharacters(in: .whitespaces), $0.value) },
            uniquingKeysWith: +
        )
        let rewrite = MarkdownReferences.rewrite(
            bytes,
            parsed: parsed,
            { move.destination(for: $0, in: folder) },
            wiki: move.wiki == nil ? nil : { target in
                let written = target.trimmingCharacters(in: .whitespaces)
                if let earlier, let taken = earlier.taken[written] {
                    // Taken, it's never rewritten, and stays so for the next follow of the item while the note reads it.
                    if counts[written, default: 0] > 0 {
                        history.taken[written] = taken
                        if earlier.written.contains(written) {
                            carriedWritten.insert(written)
                        }
                    }
                    // Said where it may lead amiss: written by the earlier follow too, more of it read now than were taken
                    // (one written since may be the item's), or leading to the item alone now, as written.
                    let isSaid = earlier.written.contains(written) || counts[written, default: 0] > taken || move.wikiLeadsToItem(written)
                    return isSaid ? LinkFollower.ambiguousTarget : nil
                }
                let destination = move.wikiDestination(for: target, in: folder)
                if move.wikiTakes(written), let read = counts[written], read > 0 {
                    history.taken[written] = read
                }
                if let destination, destination != LinkFollower.ambiguousTarget {
                    proposed[target] = destination
                }
                return destination
            }
        )
        history.written = Set(rewrite.wikiTargets.compactMap { proposed[$0]?.trimmingCharacters(in: .whitespaces) }).union(carriedWritten)
        return (rewrite, history)
    }

    private enum Look {
        /// Gone, or not naming the item: nothing to do.
        case settled
        /// Left unread though it may lead there.
        case unread
        case read
    }

    /// Whether `note` is to be read for `move`. An alias note (a symbolic link) is left: written through, its links
    /// would be read from the wrong folder, and what it leads to may lie outside the workspace; one inside is among the
    /// notes itself. One that can't be read without holding things up (too large, or evicted to iCloud) is left as
    /// search leaves it: saying so on every move would name every such note in the workspace.
    private static func look(at note: URL, _ move: Move) -> Look {
        var info = stat()
        guard lstat(note.path, &info) == 0 else {
            return .settled
        }
        guard info.st_mode & S_IFMT == S_IFREG, WorkspaceSearcher.isReadable(info) else {
            return .unread
        }
        return move.mentionsName(of: note) ? .read : .settled
    }

    /// An item's move from `old` to `new`, as links name it.
    struct Move {
        /// Their paths past symbolic links (`canonical`), as each note's links are resolved and written from its own.
        let old: String
        let new: URL
        /// Whether its volume tells names apart by case, where `Trip.md` and `trip.md` are different files.
        let isCaseSensitive: Bool
        /// What every spelling of a link to it, by its old name or new one, holds one of, its ASCII letters lowered
        /// (`LinkFollower.needles`).
        let needles: [[UInt8]]
        /// The workspace's files, for wiki links, when its root is known.
        let wiki: WikiIndex?

        init(old: URL, new: URL, root: URL? = nil) {
            let oldPath = LinkFollower.canonical(old)
            let newPath = LinkFollower.canonical(new)
            self.old = oldPath
            self.new = URL(fileURLWithPath: newPath)
            let volume = new.deletingLastPathComponent()
            let keys = try? volume.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            let isCaseSensitive = keys?.volumeSupportsCaseSensitiveNames == true
            self.isCaseSensitive = isCaseSensitive
            // The new name's too: a link reaching into a folder by one inside it (`[[Sub/Kyoto]]`) may lead elsewhere
            // once the folder takes that name, and one to another note of the new name may lead to the item now.
            let oldNeedles = LinkFollower.needles(for: old.deletingPathExtension().lastPathComponent)
            let newNeedles = LinkFollower.needles(for: new.deletingPathExtension().lastPathComponent)
            // Either name having none reads every note.
            needles = oldNeedles.isEmpty || newNeedles.isEmpty ? [] : oldNeedles + newNeedles
            // Whichever place is there (the mover makes its move before the item lands), a folder linked in included.
            let isFolder = [new, old].contains { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
            wiki = root.map { WikiIndex(root: $0, old: old, new: new, isFolder: isFolder, isCaseSensitive: isCaseSensitive) }
        }

        func isAtNew(_ note: URL) -> Bool {
            let path = LinkFollower.canonical(note)
            return path == new.path || path.hasPrefix(new.path + "/")
        }

        /// Whether `note`'s bytes hold one of `needles`, ASCII letters in any case, before it's decoded and parsed. A
        /// note in another encoding (UTF-16, or a legacy one, read as not being UTF-8), whose bytes may spell a name
        /// with other letters otherwise, is always read.
        func mentionsName(of note: URL) -> Bool {
            // Read, not mapped: another app saving it in place, shorter, would leave a mapping's end unbacked.
            guard !needles.isEmpty, let data = try? Data(contentsOf: note) else {
                return true
            }
            return LinkFollower.mayHold(data, any: needles)
        }

        /// What `destination`, written in a note in `folder`, becomes: `nil` unless it led to the item or into it.
        func destination(for destination: String, in folder: URL) -> String? {
            guard let file = AssetAwareMover.localFile(destination, in: folder) else {
                return nil
            }
            let path = LinkFollower.canonical(file)
            let target: URL
            if comparable(path) == comparable(old) {
                target = new
            } else if comparable(path).hasPrefix(comparable(old) + "/") {
                target = new.appendingPathComponent(String(path.dropFirst(old.count + 1)))
            } else {
                return nil
            }
            // A spelling that still leads there, and isn't the old name as written (a note renamed only in case, written in
            // a third, where the volume doesn't tell case apart), stays as written. The old name takes the new case, as
            // a reader that tells case apart (a website, Linux) needs.
            guard comparable(target.path) != comparable(path) || namesOldExactly(file, reaching: path) else {
                return nil
            }
            let (written, suffix) = AssetAwareMover.splitPath(destination.trimmingCharacters(in: .whitespaces))
            let from = URL(fileURLWithPath: folder.canonicalFilePath)
            let relative = AssetAwareMover.encoded(AssetAwareMover.relativePath(of: target, from: from))
            // A folder written with its slash keeps it.
            return relative + (written.hasSuffix("/") && !relative.hasSuffix("/") ? "/" : "") + suffix
        }

        /// Whether `file`, a link's target as written, spells the item's old name exactly, case and all: its component
        /// for the item, counted from its end, as `path` (`file` resolved, which takes the case on disk) reaches past it.
        private func namesOldExactly(_ file: URL, reaching path: String) -> Bool {
            let rest = (path as NSString).pathComponents.count - (old as NSString).pathComponents.count
            let written = file.standardizedFileURL.pathComponents
            guard rest >= 0, written.count > rest else {
                return false
            }
            return written[written.count - 1 - rest] == (old as NSString).lastPathComponent
        }

        private func comparable(_ path: String) -> String {
            isCaseSensitive ? path : path.lowercased()
        }
    }

    /// Byte strings, ASCII letters lowered, one of which every spelling of a link to an item named `name` holds: its
    /// longest run of ASCII letters and digits; where that's shorter than 3 and the name has others (日本, Заметки), its
    /// longest run of letters and digits in any script, in each case and normalization form, as written and
    /// percent-encoded. None, so every note is read, for a name with no letters or digits.
    static func needles(for name: String) -> [[UInt8]] {
        let ascii = longestRun(in: name) { $0.isASCII && ($0.isLetter || $0.isNumber) }.lowercased()
        let any = longestRun(in: name) { $0.isLetter || $0.isNumber }
        guard ascii.count < 3, any.unicodeScalars.contains(where: { !$0.isASCII }) else {
            return ascii.isEmpty ? [] : [Array(ascii.utf8)]
        }
        var forms: Set<[UInt8]> = []
        for cased in [any, any.lowercased(), any.uppercased(), any.capitalized] {
            for form in [cased.precomposedStringWithCanonicalMapping, cased.decomposedStringWithCanonicalMapping] {
                forms.insert(form.utf8.map(lowered))
                forms.insert(form.utf8.flatMap { $0 < 0x80 ? [lowered($0)] : Array(String(format: "%%%02x", $0).utf8) })
            }
        }
        return Array(forms)
    }

    private static func longestRun(in name: String, of kind: (Character) -> Bool) -> String {
        let runs = name.split { !kind($0) }
        return runs.max { $0.count < $1.count }.map(String.init) ?? ""
    }

    /// Whether `bytes`, their ASCII letters lowered, hold `needle`.
    static func holds(_ bytes: UnsafeRawBufferPointer, _ needle: [UInt8]) -> Bool {
        guard let first = needle.first, bytes.count >= needle.count else {
            return needle.isEmpty
        }
        for start in 0...(bytes.count - needle.count) where lowered(bytes[start]) == first {
            var matched = 1
            while matched < needle.count, lowered(bytes[start + matched]) == needle[matched] {
                matched += 1
            }
            if matched == needle.count {
                return true
            }
        }
        return false
    }

    /// Whether `data`, a text file's bytes, may hold one of `needles` (`needles(for:)`): it does, or its encoding hides
    /// them (UTF-16, or a needle's letters beyond ASCII in another encoding than UTF-8). No needles may be in anything.
    static func mayHold(_ data: Data, any needles: [[UInt8]]) -> Bool {
        guard !needles.isEmpty, !data.starts(with: [0xFF, 0xFE]), !data.starts(with: [0xFE, 0xFF]) else {
            return true
        }
        return data.withUnsafeBytes { bytes in
            needles.contains { holds(bytes, $0) } || needles.contains { $0.contains { $0 >= 0x80 } } && !isUTF8(bytes)
        }
    }

    /// Whether `bytes` are valid UTF-8, checked in place.
    private static func isUTF8(_ bytes: UnsafeRawBufferPointer) -> Bool {
        (try? UTF8Span(validating: bytes.assumingMemoryBound(to: UInt8.self).span)) != nil
    }

    private static func lowered(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }

    /// `url`'s path past the symbolic links of the folders it's in, `/private/var` and `/var` alike: the part that's
    /// there resolved, and the rest (a place something left) as written. Its own name stays as it is, so a link to a
    /// symbolic link (an alias note) stays a link to it, not to what it leads to.
    static func canonical(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        var existing = standardized.deletingLastPathComponent()
        var rest = [standardized.lastPathComponent]
        while !FileNames.exists(existing), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return rest.reduce(existing.canonicalFilePath) { ($0 as NSString).appendingPathComponent($1) }
    }
}
