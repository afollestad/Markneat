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
            guard typed.lowerBound <= span.range.upperBound
                || text[span.range.upperBound..<typed.lowerBound].allSatisfy(Self.continuingPunctuation.contains)
                && isWrittenBare(span, in: text) else {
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

    /// This content, just typed in where `typed` now lies in place of `removed` characters, with its autolinks
    /// following the typing (`followingAutolinks(typed:replacing:)`), less one the typing replaced whole: one whose text
    /// is now only what was typed (its text selected, and a key typed over it, or an input method's composition, which
    /// is `composed`), showing no address. What's typed is no more of it, and an address typed on is plain text, which
    /// GFM links once written, as any typed address is. One that does show an address (a pasted one) follows it where it
    /// can (`followingAutolinks`: an address of its kind); a Replace keeps one, its text taking the link
    /// (`replacing(_:with:)`).
    public func followingTyping(typed: Range<Int>, replacing removed: Int, composed: Bool = false) -> InlineContent {
        var content = self
        // One character, a key, or a composition, typed a key at a time: text put in whole otherwise (a transformation)
        // is the link's text, kept as a Replace keeps it.
        if removed > 0, !typed.isEmpty, typed.upperBound <= length, spans.contains(where: { $0.range == typed && $0.style.autolink != nil }),
           composed || String(decoding: Array(text.utf16)[typed], as: UTF16.self).count == 1 {
            content.spans.removeAll { $0.range == typed && $0.style.autolink != nil }
        }
        return content.followingAutolinks(typed: typed, replacing: removed)
    }

    /// This content, just pasted into where `pasted` lies, its autolinks following the paste as they follow typing
    /// (`followingAutolinks(typed:replacing:)`). Between two halves of one autolink (one link ending where the paste
    /// starts and starting where it ends: one it went inside of, or two a deletion just made one), the paste is that
    /// link's text too where the whole then shows its own address (`v2/` pasted after `/browse/` in `…/browse/ABC-123`), as
    /// typing inside one keeps it: followed apart, the first half would take the address ending with the paste
    /// (`…/browse/v2/`) and the second keep the old one. Anything else between them (a blank or `<`, styles of the
    /// paste's own) leaves both halves at the address they had.
    ///
    /// A link the paste starts against is left as it was too where styles of the paste's own come before its first blank
    /// or `<`, as far as GFM could take the paste into it: a link's end cut and pasted back comes back as an inline link (its
    /// text no address), which would otherwise send the link before it to the address cut short. So is one the paste's
    /// keys, typed one at a time, wouldn't reach past the first of, and one the paste only ends against
    /// (`followingAutolinks(pastedAt:)`).
    func followingPaste(_ pasted: Range<Int>) -> InlineContent {
        guard let before = spans.firstIndex(where: { $0.range.upperBound == pasted.lowerBound && $0.style.autolink != nil }) else {
            return followingAutolinks(pastedAt: pasted)
        }
        let units = Array(text.utf16)
        let joinable = pasted.lowerBound..<(units[pasted].firstIndex(where: Self.endsLink) ?? pasted.upperBound)
        guard !spans.contains(where: { $0.range.overlaps(joinable) }) else {
            return self
        }
        guard let after = spans.firstIndex(where: { $0.range.lowerBound == pasted.upperBound && $0.style == spans[before].style }) else {
            return followingAutolinks(pastedAt: pasted)
        }
        // Styles past a blank or `<` need no look: with one in, the whole shows no address.
        var joined = self
        joined.spans[before] = InlineSpan(spans[before].range.lowerBound..<spans[after].range.upperBound, spans[before].style)
        joined.spans.remove(at: after)
        let followed = joined.followingAutolinks(typed: pasted, replacing: 0)
        let link = followed.spans[before]
        let shown = String(decoding: units[link.range], as: UTF16.self)
        return link.style.autolink?.ownAddressScheme(showing: shown) == nil ? self : followed
    }

    /// Whether this content, pasted at a link's end, goes on from it as keys typed one at a time would: no style of its
    /// own comes before its first blank or `<`, as far as GFM could take it into the link, where `followingPaste(_:)`
    /// leaves the link as it was.
    var joinsLinksAsTyped: Bool {
        let joinable = 0..<text.utf16.prefix(while: { !Self.endsLink($0) }).count
        return !spans.contains { $0.range.overlaps(joinable) }
    }

    /// `followingAutolinks(typed:replacing:)` over `pasted`, but for a link the paste only ends against, and one its
    /// keys wouldn't reach past the first of (`keysReach(_:pastedAt:in:)`). Text put in before a link is no more of it,
    /// as typing's isn't, and a link's start cut and pasted back (as an inline link) would otherwise send the rest of it
    /// to the address its own text shows (`doe@example.com` after `john.`). Following changes spans in place, so each
    /// keeps its index.
    private func followingAutolinks(pastedAt pasted: Range<Int>) -> InlineContent {
        var followed = followingAutolinks(typed: pasted, replacing: 0)
        let units = Array(text.utf16)
        for index in spans.indices where followed.spans[index] != spans[index]
            && (spans[index].range.lowerBound >= pasted.upperBound || !keysReach(spans[index], pastedAt: pasted, in: units)) {
            followed.spans[index] = spans[index]
        }
        return followed
    }

    /// Whether keys typed one at a time where `pasted` lies would reach past the first one into `span`, an autolink
    /// still showing its own address that ends before them: not past sentence punctuation after one not written bare
    /// (`,foo` after `<https://example.com>`), nor past a first key that alone joins nothing (a quote, an emphasis
    /// delimiter, a `)` GFM leaves off, a closing character). Text typing kept apart from a link (a possessive `'s`
    /// after `https://github.com`), cut and pasted back, would otherwise join it, as GFM reads the whole. A link cut
    /// short does take the paste in: put in for its end, the paste goes on as its end, as keys typed over the selection
    /// would.
    private func keysReach(_ span: InlineSpan, pastedAt pasted: Range<Int>, in units: [UInt16]) -> Bool {
        guard let link = span.style.autolink, span.range.upperBound <= pasted.lowerBound,
              link.ownAddressScheme(showing: String(decoding: units[span.range], as: UTF16.self)) != nil,
              let first = units[pasted].firstIndex(where: { !Self.continuingPunctuation.contains($0) }) else {
            return true
        }
        if first > span.range.upperBound, !isWrittenBare(span, in: units) {
            return false
        }
        return addressed(units, Candidate(range: span.range.lowerBound..<(first + 1), least: first + 1, joins: true), kindOf: link) != nil
    }

    /// Whether `span`'s run writes its text as it is: bare, not in `<…>`.
    private func isWrittenBare(_ span: InlineSpan, in units: [UInt16]) -> Bool {
        origins.contains { $0.displayRange == span.range && $0.source == String(decoding: units[span.range], as: UTF16.self) }
    }

    /// This content as a save writes it: each autolink cut short, its text the start of the address it showed but no
    /// longer showing it (backspaced mid-edit to `https://example.`, or its end deleted), goes to the address GFM reads
    /// at the start of its own text, written bare where GFM ends it there; one whose text GFM links nothing in
    /// (`me@example.`) goes, its text written plain. Written as an inline link instead, it would keep an
    /// address its text never showed for good, and read back, no longer follow typing. The editor's view goes on showing
    /// the link as it was, which typing on follows (`followingAutolinks(typed:replacing:)`) and the next save settles
    /// again.
    ///
    /// Only its own text, and only where a blank, `<`, or the block's end follows it: text right after it (a Replace of
    /// its end) is part of the address the person sees. Left as it is (written as an inline link to its old address): text
    /// holding a blank (a Replace's words, which keep the link by design, or a space typed inside it), showing no
    /// address (words), or more past the address than punctuation GFM leaves off (a character typed inside it); text
    /// another style starts or ends in or the parse reads as more than text; one beside another link; an address the
    /// `<…>` form a bare link falls back to can't hold (`ownAddress(_:)`); and a destination whose scheme GFM's address
    /// wouldn't keep (an `https://` link edited to `www.` text).
    public func settlingStaleAutolinks() -> InlineContent {
        guard spans.contains(where: { $0.style.autolink != nil }) else {
            return self
        }
        let units = Array(text.utf16)
        var result = self
        var settled: [Int: InlineSpan?] = [:]
        for number in spans.indices {
            guard let written = settledAutolink(number, in: units) else {
                continue
            }
            settled[number] = written
            if let span = written {
                // Bare, as typing on joins only a link written so (where GFM wouldn't end it there, it's written in `<…>`).
                result.origins.removeAll { $0.displayRange.overlaps(span.range) }
                result.origins.append(InlineOrigin(displayRange: span.range, source: String(decoding: units[span.range], as: UTF16.self)))
                result.origins.sort { $0.displayRange.lowerBound < $1.displayRange.lowerBound }
            }
        }
        for (number, span) in settled.sorted(by: { $0.key > $1.key }) {
            if let span {
                result.spans[number] = span
            } else {
                result.spans.remove(at: number)
            }
        }
        return result
    }

    /// What a save writes for span `number` of `units` (`settlingStaleAutolinks()`): the link it goes to, or `.some(nil)`
    /// where it goes; `nil` where it's written as it is (not an autolink whose text no longer shows its destination, or
    /// one that keeps it).
    private func settledAutolink(_ number: Int, in units: [UInt16]) -> InlineSpan?? {
        let span = spans[number]
        guard span.range.upperBound <= units.count, !span.range.isEmpty, var link = span.style.autolink,
              case let shown = String(decoding: units[span.range], as: UTF16.self), link.ownAddressScheme(showing: shown) == nil else {
            return nil
        }
        let others = spans.indices.filter { $0 != number }.map { spans[$0] }
        let inside = { (edge: Int) in edge > span.range.lowerBound && edge < span.range.upperBound }
        // Cut short at its end: its text the start of the address it showed (an edit inside it, a `)` typed, is the
        // person's), and text right after it (a Replace of its end, `org later` for `com now`) part of what they see as the
        // address.
        let forms = [link.destination, String(link.destination.trimmingPrefix("mailto:")), String(link.destination.trimmingPrefix("http://"))]
        guard forms.contains(where: { $0.hasPrefix(shown) }),
              span.range.upperBound == units.count || Self.endsLink(units[span.range.upperBound]),
              !shown.contains(where: { $0.isWhitespace || $0.isNewline }),
              !others.contains(where: { inside($0.range.lowerBound) || inside($0.range.upperBound) }),
              // Beside another link too (part of it cut and pasted back): the two read as one there.
              !others.contains(where: { $0.style.isLink && ($0.range.overlaps(span.range) || $0.range.upperBound == span.range.lowerBound
                  || $0.range.lowerBound == span.range.upperBound) }) else {
            return nil
        }
        let read = InlineParser.parse(Array(shown.utf8), references: ReferenceTable())
        guard read.text == shown else {
            return nil
        }
        guard let found = read.spans.first(where: { $0.range.lowerBound == 0 && $0.style.isLink }) else {
            // Still the start of an address (`me@example.`), not a bare scheme (`mail`), and of one GFM links bare, which
            // typed on links again (not an app's, `obsidian://`); `www.` alone, which GFM links in the sentence around
            // it, stays a link.
            let comesBack = forms.contains { $0.hasPrefix(shown) && Self.ownAddress($0) != nil }
            return (shown.contains("@") || shown.contains("://")) && comesBack ? .some(nil) : nil
        }
        // Over all of its text but punctuation GFM leaves off a link's end (cut short past its dot): text past an address
        // otherwise (`me@example.c+om`, a character typed inside) is the person's, kept in the link they see.
        guard units[(span.range.lowerBound + found.range.count)..<span.range.upperBound].allSatisfy(Self.trailingPunctuation.contains) else {
            return nil
        }
        let range = span.range.lowerBound..<(span.range.lowerBound + found.range.count)
        let linked = String(decoding: units[range], as: UTF16.self)
        guard case .link(let address) = found.style, Self.ownAddress(linked) == address.destination,
              link.destination.hasPrefix(address.destination.dropLast(linked.count)) else {
            return nil
        }
        link.destination = address.destination
        return InlineSpan(range, .link(link))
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
        unit == 0x3C || isBlank(unit)
    }

    /// Whether the text in `range`, less the blanks at its ends, is one address and nothing more: text GFM links by
    /// itself (`ownAddress(_:)`), linked or not (one just typed has no link until a save writes it), or an autolink's
    /// text showing where it goes where `ownAddress` refuses it (`<tel:…>`, which GFM links only in `<…>`). Not another
    /// link's text that is its destination too (`[README.md](README.md)`), which is a name.
    public func isAddress(_ range: Range<Int>) -> Bool {
        let units = Array(text.utf16)
        var range = range.clamped(to: 0..<units.count)
        while let first = range.first, Self.isBlank(units[first]) {
            range = (first + 1)..<range.upperBound
        }
        while let last = range.last, Self.isBlank(units[last]) {
            range = range.lowerBound..<last
        }
        let shown = String(decoding: units[range], as: UTF16.self)
        return Self.ownAddress(shown) != nil || spans.contains { span in
            guard span.range == range, case .link(let link) = span.style else {
                return false
            }
            return link.form == .autolink && link.ownAddressScheme(showing: shown) != nil
        }
    }

    private static func isBlank(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit)?.properties.isWhitespace ?? false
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

extension LeafContent {
    /// This content as a save writes it (`InlineContent.settlingStaleAutolinks()`), cell by cell in a table row.
    func settlingStaleAutolinks() -> LeafContent {
        switch self {
        case .inline(let inline):
            .inline(inline.settlingStaleAutolinks())
        case .cells(let cells):
            .cells(cells.map { $0.settlingStaleAutolinks() })
        case .text, .none:
            self
        }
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
