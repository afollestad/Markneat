import AppKit
import MarkneatKit

/// What source mode checks spelling and grammar in (`SourceTextView.setSpellingState`): prose, as the rendered view
/// does, never code, a fence, a link's text or destination, HTML, or front matter. As the lines' coloring reads them,
/// one at a time: so indented code, and HTML or a code span over several lines, are checked here, and bracketed text
/// that isn't a link (`[sic]`) isn't, as each is colored. Coloring takes marks off what isn't prose too (`highlight`):
/// AppKit keeps the marks it finds already there, on what an edit made code (a fence or backtick typed, a Replace All).
extension SourceHighlighter {
    /// The runs of `range` in `text`, the text view's, that are prose, in order.
    func proseRuns(in range: NSRange, of text: NSString) -> [NSRange] {
        var others: [NSRange] = []
        var location = range.location
        while location < NSMaxRange(range) {
            // The line last read, without finding its ends again: a long one's marks would each read it all.
            let lineRange = lexedLine.flatMap { NSLocationInRange(location, $0.range) ? $0.range : nil }
                ?? text.lineRange(for: NSRange(location: location, length: 0))
            others += otherRuns(ofLine: lineRange, in: text)
            guard NSMaxRange(lineRange) > location else {
                break
            }
            location = NSMaxRange(lineRange)
        }
        var runs: [NSRange] = []
        var start = range.location
        // The first run reaching past `start`: the runs are apart and in order, and a line can hold many.
        var low = 0
        var high = others.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(others[middle]) <= start {
                low = middle + 1
            } else {
                high = middle
            }
        }
        for other in others[low...] {
            guard other.location < NSMaxRange(range) else {
                break
            }
            if other.location > start {
                runs.append(NSRange(location: start, length: other.location - start))
            }
            start = max(start, NSMaxRange(other))
        }
        if start < NSMaxRange(range) {
            runs.append(NSRange(location: start, length: NSMaxRange(range) - start))
        }
        return runs
    }

    /// The runs of the line at `lineRange` that aren't prose, apart (a link's text holding code is one) and in order: kept
    /// for the line until the next edit, as AppKit marks a line's misspelled words one by one.
    private func otherRuns(ofLine lineRange: NSRange, in text: NSString) -> [NSRange] {
        if let lexedLine, lexedLine.range == lineRange {
            return lexedLine.others
        }
        let content = Self.contentRange(of: lineRange, in: text)
        let line = text.substring(with: content)
        let result = MarkdownLineLexer.lex(line, startingIn: state(at: lineRange.location, in: text), isFirstLine: lineRange.location == 0)
        let sorted = result.tokens.filter { !Self.isProse($0.kind) }.map {
            NSRange(location: content.location + $0.range.lowerBound, length: $0.range.count)
        }.sorted { $0.location < $1.location }
        var others: [NSRange] = []
        for run in sorted {
            if let last = others.last, run.location <= NSMaxRange(last) {
                others[others.count - 1] = NSUnionRange(last, run)
            } else {
                others.append(run)
            }
        }
        lexedLine = (lineRange, others)
        return others
    }

    static func isProse(_ kind: MarkdownLineToken.Kind) -> Bool {
        switch kind {
        case .code, .fence, .codeBlock, .link, .url, .html, .frontMatter:
            return false
        case .headingMarker, .heading, .emphasisMarker, .quoteMarker, .listMarker, .taskBox, .thematicBreak, .escape:
            return true
        }
    }
}
