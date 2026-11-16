import Foundation

/// Autolinks (a bare or bracketed URL, `www.` link, or address, whose text is its destination by its syntax) after an
/// edit: they go on showing their own address, as they would in the Markdown a person types.
extension InlineContent {
    /// This content, just edited where `typed` now lies (the text an edit put in, empty where it only deleted) in place
    /// of `removed` characters, with each autolink the edit reached reading as GFM would read its text:
    /// - It takes in ASCII text typed against its end that GFM takes into it (`/docs` after `https://x.com`, but not a
    ///   `.` it leaves off, nor a `` ` ``, `>`, or `]` that likely closes something, until more follows), past sentence
    ///   punctuation already there (`continuingPunctuation`) while it's written bare (as only a bare link takes that
    ///   in), as far as a blank or `<`. Text in a script written without spaces, which GFM would take in too, is the
    ///   writer's; and where its text no longer shows its destination, only text an edit that removed nothing typed:
    ///   what replaced some of its text isn't more of it.
    /// - One whose text no longer shows its destination goes to the address the whole text does show (cut short to
    ///   `https://example.`, it keeps the address it had, and takes in `org` typed after); or, where the edit put text
    ///   with a blank in at its start, to the address after that blank, and over just that.
    ///
    /// Only into an address GFM links whole whose scheme the destination already carries (none, for a URL: an
    /// `https://` link edited to `www.` text stays one, rather than going to `http://`), and over text no other style
    /// starts or ends inside; anything else leaves the link as it was, its destination kept while its text shows none
    /// (a blank typed inside it, deleted again). One inside an HTML `<a>` (the only link that shares text with one)
    /// follows its text too, as GFM links that text again.
    ///
    /// The edit is told, not worked out from the text before it: text that repeats around an edit would put it
    /// elsewhere, and pair a link with another one.
    public func followingAutolinks(typed: Range<Int>, replacing removed: Int) -> InlineContent {
        guard spans.contains(where: { $0.style.autolink != nil }), typed.upperBound <= length else {
            return self
        }
        var units: [UInt16]?
        var result = self
        for (number, span) in spans.enumerated() where span.range.lowerBound <= typed.upperBound {
            guard var link = span.style.autolink else {
                continue
            }
            let text = units ?? Array(self.text.utf16)
            units = text
            // Reached: touched, or typed against past sentence punctuation after its end, while it's written bare (its run
            // writes its text as it is), as only then does GFM read what follows that punctuation into it.
            let writtenBare = {
                origins.contains { $0.displayRange == span.range && $0.source == String(decoding: text[span.range], as: UTF16.self) }
            }
            guard typed.lowerBound <= span.range.upperBound
                || text[span.range.upperBound..<typed.lowerBound].allSatisfy(Self.continuingPunctuation.contains) && writtenBare() else {
                continue
            }
            // Longest first: with what was typed against it (taking in some of that, less punctuation GFM leaves off its
            // end, `/docs,` pasted), then its own text where that no longer shows its destination.
            let stale = link.ownAddressScheme(showing: String(decoding: text[span.range], as: UTF16.self)) == nil
            var candidates: [Candidate] = []
            if !stale || removed == 0, let joined = joinedRange(of: span, typed: typed, in: text) {
                candidates.append(Candidate(range: joined, least: span.range.upperBound + 1, joins: true))
            }
            if stale {
                // Whole: cut short (a replacement of its end), it keeps the address it had.
                candidates.append(Candidate(range: span.range, least: span.range.upperBound, joins: false))
                // Text holding a blank put in at its start (a replacement starting before it): the address after the last
                // blank put in, where GFM would read one.
                if typed.lowerBound == span.range.lowerBound, case let put = typed.lowerBound..<min(typed.upperBound, span.range.upperBound),
                   !put.isEmpty, let blank = text[put].lastIndex(where: Self.endsLink), blank + 1 < span.range.upperBound {
                    candidates.append(Candidate(range: (blank + 1)..<span.range.upperBound, least: blank + 2, joins: false))
                }
            }
            let addresses = candidates.lazy.compactMap { addressed(text, $0, kindOf: link) }
            if let (range, address) = addresses.first {
                link.destination = address
                result.spans[number] = InlineSpan(range, .link(link))
            }
        }
        return result
    }

    /// Text an autolink might cover once it follows an edit: `range`, or less of it down to `least`; one that `joins`
    /// text typed against the link.
    private struct Candidate {
        let range: Range<Int>
        let least: Int
        let joins: Bool
    }

    /// The longest of `candidate`'s range of `units`, less punctuation GFM leaves off a link's end and ending at its
    /// `least` or past it, that GFM links whole as its own address of `link`'s kind, and that address. One joining text
    /// typed against the link ends on no closing character.
    private func addressed(_ units: [UInt16], _ candidate: Candidate, kindOf link: LinkSpec) -> (Range<Int>, String)? {
        let (least, joining) = (candidate.least, candidate.joins)
        var range = candidate.range
        // One at a time for the first few (a `)` that closes its `(` stays), then the rest of the run at once. A closing
        // character typed last (`` ` ``, `>`, `]`) ends no address, though GFM would take it in.
        var tries = 0
        while !range.isEmpty, range.upperBound >= least {
            let shown = String(decoding: units[range], as: UTF16.self)
            if !(joining && Self.closers.contains(units[range.upperBound - 1])), let address = Self.ownAddress(shown), address.hasSuffix(shown),
               link.destination.hasPrefix(address.dropLast(shown.count)) {
                return (range, address)
            }
            guard Self.trailingPunctuation.contains(units[range.upperBound - 1]) || Self.closers.contains(units[range.upperBound - 1]) else {
                return nil
            }
            tries += 1
            var end = range.upperBound - 1
            if tries >= 8 {
                while end > range.lowerBound, Self.trailingPunctuation.contains(units[end - 1]) {
                    end -= 1
                }
            }
            range = range.lowerBound..<end
        }
        return nil
    }

    /// The text `span`, an autolink, takes in from `typed`: past the sentence punctuation after it,
    /// the text typed against it, as far as the first blank, `<`, or non-ASCII character. `nil` where nothing was typed
    /// against it, or where another style starts or ends there, which GFM would end it at.
    private func joinedRange(of span: InlineSpan, typed: Range<Int>, in units: [UInt16]) -> Range<Int>? {
        guard !typed.isEmpty, span.range.upperBound <= typed.lowerBound else {
            return nil
        }
        var end = span.range.upperBound
        while end < typed.lowerBound, Self.continuingPunctuation.contains(units[end]) {
            end += 1
        }
        guard end == typed.lowerBound else {
            return nil
        }
        let reach = units[typed].firstIndex { Self.endsLink($0) || $0 >= 0x80 } ?? typed.upperBound
        let range = span.range.lowerBound..<reach
        let crossed = spans.contains { other in
            other != span && [other.range.lowerBound, other.range.upperBound].contains { $0 > range.lowerBound && $0 < range.upperBound }
        }
        return reach <= typed.lowerBound || crossed ? nil : range
    }

    /// What GFM leaves off the end of a bare link: `?!.,:;*_~)'"`.
    private static let trailingPunctuation = Set("?!.,:;*_~)'\"".utf16)

    /// The punctuation already after a link that text typed past it joins it across, as GFM reads it (`.org` after
    /// `https://example.`): sentence punctuation, not a quote, `)`, or an emphasis delimiter, which more likely stand
    /// apart from it (a possessive `'s`, a parenthesis closed, bold opened).
    private static let continuingPunctuation = Set("?!.,:;".utf16)

    /// What GFM takes into a bare link, but which, typed last, more likely closes a code span, a tag, or a link's text.
    private static let closers = Set("`>]".utf16)

    /// Whether GFM ends a bare link before `unit`: a blank, a line break, or `<`.
    private static func endsLink(_ unit: UInt16) -> Bool {
        unit == 0x3C || (Unicode.Scalar(unit)?.properties.isWhitespace ?? false)
    }

    /// The destination GFM gives `text` alone, as typed, when it reads as one link over all of it showing its own
    /// address (a URL, a `www.` link, an address), or `nil`: text that reads as anything else (words, part of an
    /// address, nothing) can't be an autolink's text and destination at once. The form a save writes it in (`<…>`, or an
    /// inline link for a `www.` one) must read back as that link too, or the save would fall back to safe mode
    /// (`me@e_x.com`, which GFM links bare but CommonMark's `<…>` doesn't take). Never escaped: a save writes an
    /// autolink's text as it is, bare or in `<…>`, where an escape would be part of the address.
    static func ownAddress(_ text: String) -> String? {
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        guard let destination = soleLink(in: text, showing: text), link(destination, holds: text) else {
            return nil
        }
        return destination
    }

    /// The destination of the one link `markdown` reads as, over all of its text `shown` and showing its own address.
    private static func soleLink(in markdown: String, showing shown: String) -> String? {
        let read = InlineParser.parse(Array(markdown.utf8), references: ReferenceTable())
        guard read.text == shown, read.spans.count == 1, let span = read.spans.first, span.range == 0..<read.length,
              case .link(let link) = span.style, link.ownAddressScheme(showing: shown) != nil else {
            return nil
        }
        return link.destination
    }

    private static func link(_ destination: String, holds shown: String) -> Bool {
        soleLink(in: InlineSerializer.linkHoldingAnywhere(shown, destination: destination), showing: shown) == destination
    }
}

private extension InlineStyle {
    /// The link, when this is an autolink.
    var autolink: LinkSpec? {
        if case .link(let link) = self, link.form == .autolink {
            return link
        }
        return nil
    }
}
