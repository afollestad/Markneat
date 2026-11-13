import Foundation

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
    /// The match within the file's text, in UTF-8 offsets, which a jump selects (`MarkdownDocument.position(atSourceOffset:)`).
    public let sourceRange: Range<Int>
}

/// A file's matches, in order.
public struct WorkspaceSearchResult: Sendable, Hashable, Identifiable {
    /// The file, from the workspace's root.
    public let path: String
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
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                var found = 0
                for path in files {
                    guard !Task.isCancelled, found < maxMatches else {
                        break
                    }
                    guard let text = read(WorkspacePaths.url(of: path, in: root)) else {
                        continue
                    }
                    let (matches, isTruncated) = Self.matches(of: query, in: text, limit: min(maxMatchesPerFile, maxMatches - found))
                    if !matches.isEmpty {
                        found += matches.count
                        continuation.yield(WorkspaceSearchResult(path: path, matches: matches, isTruncated: isTruncated))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Every match of `query` in `text`, up to `limit`, and whether there were more.
    static func matches(of query: String, in text: String, limit: Int = maxMatchesPerFile) -> (matches: [WorkspaceSearchMatch], isTruncated: Bool) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, limit > 0 else {
            return ([], false)
        }
        var matches: [WorkspaceSearchMatch] = []
        var lineStartByte = 0
        var lineNumber = 0
        var lineStart = text.startIndex
        while lineStart <= text.endIndex {
            if lineNumber.isMultiple(of: 1_024), Task.isCancelled {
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
        if line.distance(from: start, to: match.lowerBound) > previewLead {
            start = line.index(match.lowerBound, offsetBy: -previewLead)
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

    /// A file's text as its session would read it (`MarkdownFileStore`), so match offsets fall where its document's do;
    /// `nil` for one too big, binary, or unreadable, or anything but an ordinary file past its symlinks: a device or a
    /// pipe named like Markdown would never finish reading.
    private static func read(_ url: URL) -> String? {
        let file = url.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size <= maxFileSize,
              let data = try? Data(contentsOf: file), let decoded = try? TextDecoder.decode(data) else {
            return nil
        }
        // Decoded as UTF-8 already, so this always succeeds.
        return String(bytes: decoded.utf8, encoding: .utf8)
    }
}
