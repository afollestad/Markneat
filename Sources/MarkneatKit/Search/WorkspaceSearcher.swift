import Foundation
import Synchronization

/// One place the query was found in a file.
public struct WorkspaceSearchMatch: Sendable, Hashable, Identifiable {
    /// Its order among the file's matches.
    public let id: Int
    /// The line it's on, counting from 0.
    public let line: Int
    /// The line around it, as the results list shows it: leading space dropped, and a long line cut to a stretch around
    /// the match, marked with an ellipsis.
    public let preview: String
    /// The match within `preview`, in UTF-16 offsets.
    public let highlight: Range<Int>
    /// The match within the file's text, in UTF-8 offsets, which a jump selects where it shows
    /// (`MarkdownDocument.shownRange(ofSource:)`).
    public let sourceRange: Range<Int>
}

/// A file's matches, in order.
public struct WorkspaceSearchResult: Sendable, Hashable, Identifiable {
    /// The file, from the workspace's root.
    public let path: String
    /// What was searched for, which places a match again in the file as it is now (`relocated(_:query:in:)`).
    public let query: String
    public let matches: [WorkspaceSearchMatch]
    /// Whether the file had more matches than a file lists (`WorkspaceSearcher.maxMatchesPerFile`).
    public let isTruncated: Bool

    public var id: String { path }
}

/// Searches a workspace's Markdown files for text, as Edit ▸ Find ▸ Find in Workspace… does: their Markdown as written,
/// not as rendered, ignoring case and diacritics, line by line, so no match spans two lines.
public enum WorkspaceSearcher {
    /// The most matches one file lists, and the most a search finds before it stops.
    public static let maxMatchesPerFile = 100
    public static let maxMatches = 2_000
    /// Files larger than this aren't read: a search would hold each one whole.
    static let maxFileSize = 50_000_000
    /// How much of a long line a preview shows before its match, and in all.
    static let previewLead = 40
    static let previewLength = 160

    /// Each file with matches, in `files`' order, as it's read, off the main actor. Stops when the stream's consumer
    /// does, or at `maxMatches`.
    public static func search(_ query: String, in files: [String], root: URL) -> AsyncStream<WorkspaceSearchResult> {
        search(query, in: files, root: root, reading: read)
    }

    /// `search(_:in:root:)`, reading each file with `read`.
    ///
    /// The search runs on a dispatch queue rather than as a task: a read stuck on a slow volume holds its thread until
    /// it returns, cancelled or not, and searches typed over one after another would hold every one of Swift's shared
    /// threads, which the app's other work off the main actor waits on.
    static func search(
        _ query: String,
        in files: [String],
        root: URL,
        reading read: @escaping @Sendable (URL) -> String?
    ) -> AsyncStream<WorkspaceSearchResult> {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return AsyncStream { continuation in
            let stop = SearchStop()
            DispatchQueue.global(qos: .userInitiated).async {
                var found = 0
                for path in files {
                    guard !stop.isStopped, found < maxMatches else {
                        break
                    }
                    guard let text = read(WorkspacePaths.url(of: path, in: root)) else {
                        continue
                    }
                    let limit = min(maxMatchesPerFile, maxMatches - found)
                    let (matches, isTruncated) = Self.matches(of: needle, in: text, limit: limit) { stop.isStopped }
                    if !matches.isEmpty {
                        found += matches.count
                        continuation.yield(WorkspaceSearchResult(path: path, query: needle, matches: matches, isTruncated: isTruncated))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                stop.stop()
            }
        }
    }

    /// The files of a search's results that it wouldn't find now.
    public struct Outdated: Equatable, Sendable {
        /// Locked, through a link too, or taken off this device, as iOS does with a file changed elsewhere, locked maybe.
        public var locked: Set<String> = []
        /// Renamed, maybe before a lock, or deleted.
        public var gone: Set<String> = []
    }

    /// Which of `results` a lock may have taken back since. With `events`, only locked ones they tell of, as an app may take a
    /// file away for a moment to save it.
    public static func outdated(among results: [String], after events: [WorkspaceFileEvent]? = nil, in root: URL) async -> Outdated {
        await withCheckedContinuation { continuation in
            // Not a task, as `search(_:in:root:reading:)` says.
            DispatchQueue.global(qos: .userInitiated).async {
                let isUntold = events?.contains { !$0.flags.isDisjoint(with: [.mustRescan, .rootChanged]) } ?? true
                let changed = Set(events?.map(\.path) ?? [])
                let folder = FileTreeLister.realPath(of: root)
                var outdated = Outdated()
                for path in results where isUntold || Self.isTold(of: path, in: folder, by: changed) {
                    let url = WorkspacePaths.url(of: path, in: root)
                    var info = stat()
                    if stat(url.path, &info) != 0 {
                        if events == nil {
                            outdated.gone.insert(path)
                        }
                    } else if isTakenBack(info, isLocked: MarkdownFileStore.isLocked(url)) {
                        outdated.locked.insert(path)
                    }
                }
                continuation.resume(returning: outdated)
            }
        }
    }

    /// Reads only a file held here: another would download first.
    static func isTakenBack(_ info: stat, isLocked: @autoclosure () -> Bool) -> Bool {
        info.st_flags & UInt32(SF_DATALESS) != 0 || isReadable(info) && isLocked()
    }

    /// Whether `changed` holds the file at `path` in `folder`, or a folder above it: one moved in says nothing of its files.
    private static func isTold(of path: String, in folder: String, by changed: Set<String>) -> Bool {
        var path = path
        while !path.isEmpty {
            if changed.contains(folder + "/" + path) {
                return true
            }
            path = (path as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Every match of `query` in `text`, up to `limit`, and whether there were more.
    static func matches(
        of query: String,
        in text: String,
        limit: Int = maxMatchesPerFile,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) -> (matches: [WorkspaceSearchMatch], isTruncated: Bool) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, limit > 0 else {
            return ([], false)
        }
        var matches: [WorkspaceSearchMatch] = []
        var lineStartByte = 0
        var lineNumber = 0
        var lineStart = text.startIndex
        while lineStart <= text.endIndex {
            if lineNumber.isMultiple(of: 1_024), isCancelled() {
                break
            }
            let lineEnd = text[lineStart...].firstIndex { $0 == "\n" || $0 == "\r\n" || $0 == "\r" } ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            var searchFrom = line.startIndex
            while searchFrom < line.endIndex,
                  let found = line.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchFrom..<line.endIndex),
                  // A query of nothing but combining marks folds to nothing, and matches nothing anywhere.
                  !found.isEmpty {
                guard matches.count < limit else {
                    return (matches, true)
                }
                let start = lineStartByte + text.utf8.distance(from: lineStart, to: found.lowerBound)
                let end = start + text.utf8.distance(from: found.lowerBound, to: found.upperBound)
                let (preview, highlight) = Self.preview(of: line, around: found)
                matches.append(
                    WorkspaceSearchMatch(id: matches.count, line: lineNumber, preview: preview, highlight: highlight, sourceRange: start..<end)
                )
                searchFrom = found.upperBound
            }
            guard lineEnd < text.endIndex else {
                break
            }
            let next = text.index(after: lineEnd)
            lineStartByte += text.utf8.distance(from: lineStart, to: next)
            lineStart = next
            lineNumber += 1
        }
        return (matches, false)
    }

    /// The line as a result shows it, and the match's place in that.
    private static func preview(of line: Substring, around match: Range<Substring.Index>) -> (String, Range<Int>) {
        var start = line.firstIndex { !$0.isWhitespace } ?? line.startIndex
        if start > match.lowerBound {
            start = match.lowerBound
        }
        var prefix = ""
        // Counted back from the match, not on from the line's start, so a long line's previews cost the same anywhere.
        if let lead = line.index(match.lowerBound, offsetBy: -previewLead, limitedBy: start), lead > start {
            start = lead
            prefix = "…"
        }
        var end = line.index(start, offsetBy: previewLength, limitedBy: line.endIndex) ?? line.endIndex
        if end < match.upperBound {
            end = match.upperBound
        }
        let suffix = end < line.endIndex ? "…" : ""
        let lower = prefix.utf16.count + line[start..<match.lowerBound].utf16.count
        let upper = lower + line[match].utf16.count
        return (prefix + line[start..<end] + suffix, lower..<upper)
    }

    /// Where `match`, found in its file's text as it was, falls in `text`, the file's text now, as edits since may have
    /// moved it: in place while its line still reads the same around it (its preview), otherwise at the query's place
    /// that reads the same, or failing that any, nearest by order among the file's matches, then by line (lines added
    /// or taken out above move a match's line, but not its order unless they held the query too); `nil` once the query
    /// is nowhere in it. Looks only as far as `maxMatchesPerFile` matches past the match's own, so a file the query
    /// fills costs no more than its search did. In UTF-8 offsets.
    public static func relocated(_ match: WorkspaceSearchMatch, query: String, in text: String) -> Range<Int>? {
        if let found = preview(at: match.sourceRange, of: query, in: text), found.0 == match.preview, found.1 == match.highlight {
            return match.sourceRange
        }
        let candidates = matches(of: query, in: text, limit: match.id + maxMatchesPerFile).matches
        let nearest = candidates.min { lhs, rhs in
            func rank(_ candidate: WorkspaceSearchMatch) -> [Int] {
                let readsTheSame = candidate.preview == match.preview && candidate.highlight == match.highlight
                return [readsTheSame ? 0 : 1, abs(candidate.id - match.id), abs(candidate.line - match.line)]
            }
            return rank(lhs).lexicographicallyPrecedes(rank(rhs))
        }
        return nearest?.sourceRange
    }

    /// The preview a match at `range` in `text` shows, if `query` is there.
    private static func preview(at range: Range<Int>, of query: String, in text: String) -> (String, Range<Int>)? {
        let utf8 = text.utf8
        guard let start = utf8.index(utf8.startIndex, offsetBy: range.lowerBound, limitedBy: utf8.endIndex),
              let end = utf8.index(start, offsetBy: range.count, limitedBy: utf8.endIndex),
              start.samePosition(in: text.unicodeScalars) != nil, end.samePosition(in: text.unicodeScalars) != nil,
              text[start..<end].compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame else {
            return nil
        }
        // By bytes: a line break always starts a character of its own, and stepping back over characters such as flags
        // re-reads every one before them.
        let isBreak: (UInt8) -> Bool = { $0 == 0x0A || $0 == 0x0D }
        let lineStart = utf8[..<start].lastIndex(where: isBreak).map { utf8.index(after: $0) } ?? text.startIndex
        let lineEnd = utf8[end...].firstIndex(where: isBreak) ?? text.endIndex
        return preview(of: text[lineStart..<lineEnd], around: start..<end)
    }

    /// Where `match`, found in its file on disk, falls in `document` as it is now: its text written out first when it's
    /// `isEdited` (edits not saved yet), whose offsets no longer match the file's, and the place found there carried back
    /// past blanks `document` holds that the text doesn't (`MarkdownDocument.position(of:in:endingRange:)`).
    @concurrent
    public static func place(
        of match: WorkspaceSearchMatch,
        query: String,
        in document: MarkdownDocument,
        isEdited: Bool
    ) async -> (start: DocumentPosition, end: DocumentPosition)? {
        // Written without the check in context, which could read it back as other blocks than the document's.
        let written = isEdited ? MarkdownSerializer.serialize(document, verifyingContext: false) : nil
        let placed = written?.document ?? document
        guard let text = String(bytes: written?.bytes ?? document.source.bytes, encoding: .utf8),
              let range = relocated(match, query: query, in: text), let (start, end) = placed.shownRange(ofSource: range) else {
            return nil
        }
        guard written != nil else {
            return (start, end)
        }
        let carried = document.position(of: start, in: placed)
        return (carried, max(carried, document.position(of: end, in: placed, endingRange: true)))
    }

    /// A file's text as its session would read it (`MarkdownFileStore`), so match offsets fall where its document's do;
    /// `nil` for one `isReadable(_:)` turns away, unreadable, or locked.
    static func read(_ url: URL) -> String? {
        let file = url.resolvingSymlinksInPath()
        var info = stat()
        guard stat(file.path, &info) == 0, isReadable(info), let data = try? Data(contentsOf: file),
              !LockedNoteEnvelope.isLocked(data), let decoded = try? TextDecoder.decode(data) else {
            return nil
        }
        // Decoded as UTF-8 already, so this always succeeds.
        return String(bytes: decoded.utf8, encoding: .utf8)
    }

    /// Whether search reads a file: an ordinary one past its symlinks (a device or a pipe named like Markdown would never
    /// finish reading), no bigger than `maxFileSize`, and held here: a file a cloud provider evicted (iCloud Drive's)
    /// would download as it's read, holding the search until it arrived.
    static func isReadable(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_size <= maxFileSize && info.st_flags & UInt32(SF_DATALESS) == 0
    }
}

/// Whether a search's consumer has stopped listening, which the search checks between files and lines.
private final class SearchStop: Sendable {
    private let stopped = Atomic(false)

    var isStopped: Bool {
        stopped.load(ordering: .relaxed)
    }

    func stop() {
        stopped.store(true, ordering: .relaxed)
    }
}
