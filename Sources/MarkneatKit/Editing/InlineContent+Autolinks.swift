import Foundation

/// Autolinks (a bare or bracketed URL, `www.` link, or address, whose text is its destination by its syntax) after an
/// edit: they go on showing their own address, as they would in the Markdown a person types.
extension InlineContent {
    /// This content, just edited where `typed` now lies in place of `removed` characters, with each autolink the edit
    /// reached reading as GFM would read its text: taking in text typed against its end, or going to the address its text
    /// now shows. Anything GFM wouldn't link whole under the destination's scheme leaves the link as it was
    /// (`DocumentEditTests+LinkFollowing`, `DocumentEditTests+SilentChanges`).
    ///
    /// The edit is told, not worked out from the text before it: text that repeats around an edit would put it
    /// elsewhere, and pair a link with another one.
    public func followingAutolinks(typed: Range<Int>, replacing removed: Int) -> InlineContent {
        // Reached at most: ending past what continues a link (`continuingPunctuation`) alone before the edit. Found first,
        // by offsets alone, so typing in a 10 MB paragraph reads its text whole only with a link there.
        guard typed.upperBound <= length, case let reach = reach(before: typed.lowerBound), case let reached = spans.indices.filter({ number in
            let range = spans[number].range
            return range.lowerBound <= typed.upperBound && range.upperBound >= reach && spans[number].style.autolink != nil
        }), !reached.isEmpty else {
            return self
        }
        let text = Array(self.text.utf16)
        var result = self
        for number in reached {
            let span = spans[number]
            guard var link = span.style.autolink else {
                continue
            }
            // Reached: touched, or typed against past what continues it.
            guard typed.lowerBound <= span.range.upperBound || continues(span, with: typed, in: text) else {
                continue
            }
            // Longest first: with what was typed against it, then its own text where that no longer shows its destination.
            // A stale one joins only text an edit that removed nothing typed: what replaced some of its text isn't more of it.
            let stale = link.ownAddressScheme(showing: String(decoding: text[span.range], as: UTF16.self)) == nil
            var candidates: [Candidate] = []
            if !stale || removed == 0, let joined = joinedRange(of: span, typed: typed, in: text) {
                candidates.append(Candidate(range: joined, least: span.range.upperBound + 1, joins: true))
            }
            if stale {
                // Whole: cut short, it keeps the address it had.
                candidates.append(Candidate(range: span.range, least: span.range.upperBound, joins: false))
                // Text holding a blank put in at its start: the address after the last blank put in, where GFM would read one.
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
    /// following the typing (`followingAutolinks(typed:replacing:)`), less one the typing replaced whole, whose text is
    /// now only what was typed (a key, or an input method's composition, which is `composed`): what's typed is no more
    /// of it, and an address typed on is plain text, which GFM links once written. `old` is the content before the edit.
    public func followingTyping(typed: Range<Int>, replacing removed: Int, composed: Bool = false, from old: InlineContent) -> InlineContent {
        var content = self
        // One character, a key, or a composition, typed a key at a time: text put in whole otherwise (a transformation)
        // is the link's text, kept as a Replace keeps it.
        if removed > 0, !typed.isEmpty, typed.upperBound <= length, spans.contains(where: { $0.range == typed && $0.style.autolink != nil }),
           composed || String(decoding: Array(text.utf16)[typed], as: UTF16.self).count == 1 {
            content.spans.removeAll { $0.range == typed && $0.style.autolink != nil }
        }
        guard typed.upperBound <= length, case let reach = reach(before: typed.lowerBound), case let reached = content.spans.indices.filter({ index in
            let range = content.spans[index].range
            return range.lowerBound <= typed.upperBound && range.upperBound >= reach && content.spans[index].style.autolink != nil
        }), !reached.isEmpty else {
            return content
        }
        let (units, oldUnits) = (Array(text.utf16), Array(old.text.utf16))
        // A bare link stays so as it's typed in or against, or it wouldn't take in what comes past punctuation next (`/page`,
        // then `.html`). So does one with no source of its own, as in a run just styled, edited, or cut short.
        let bare = reached.filter { index in
            let range = content.spans[index].range
            let start = range.lowerBound < typed.upperBound ? range.lowerBound : range.lowerBound - typed.count + removed
            return old.spans.contains { span in
                span.range.lowerBound == start && span.style.autolink != nil && (old.isWrittenBare(span, in: oldUnits) || !old.hasSource(span))
            }
        }
        var marked = content
        for index in bare where !content.isWrittenBare(content.spans[index], in: units) {
            marked.writeBare(content.spans[index].range, of: units)
        }
        // Following changes spans in place, so each keeps its index.
        var followed = marked.followingAutolinks(typed: typed, replacing: removed)
        followed.origins = content.origins
        for index in reached {
            let (before, after) = (content.spans[index].range, followed.spans[index])
            let rejoined = typed.lowerBound > before.upperBound && after.range.upperBound > before.upperBound
            // Left as it was, it leaves the source of the run around it, which deleting the key brings back.
            if after != content.spans[index], bare.contains(index) || rejoined, !followed.isWrittenBare(after, in: units),
               after.style.autolink?.ownAddressScheme(showing: String(decoding: units[after.range], as: UTF16.self)) != nil {
                followed.writeBare(after.range, of: units)
            }
        }
        return followed
    }

    /// This content, just pasted into where `pasted` lies, its autolinks following the paste as they follow typing
    /// (`followingAutolinks(typed:replacing:)`; `DocumentEditTests+PasteLinks`). Between two halves of one autolink, the
    /// paste is that link's text too where the whole then shows its own address: followed apart, the first half would
    /// take the address ending with the paste and the second keep the old one. Anything else between them leaves both
    /// halves at the address they had.
    ///
    /// A link the paste starts against is left as it was where styles of the paste's own come before its first blank or
    /// `<`: a link's end cut and pasted back comes back as an inline link, which would otherwise send the link before it
    /// to the address cut short.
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
    /// own comes before its first blank or `<` (`followingPaste(_:)`).
    var joinsLinksAsTyped: Bool {
        let joinable = 0..<text.utf16.prefix(while: { !Self.endsLink($0) }).count
        return !spans.contains { $0.range.overlaps(joinable) }
    }

    /// `followingAutolinks(typed:replacing:)` over `pasted`, but for a link the paste only ends against, and one its
    /// keys wouldn't reach past the first of (`keysReach(_:pastedAt:in:)`). Text put in before a link is no more of it,
    /// and a link's start cut and pasted back (as an inline link) would otherwise send the rest of it to the address its
    /// own text shows. Following changes spans in place, so each keeps its index.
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
    /// still showing its own address that ends before them: not past sentence punctuation after one not written bare,
    /// nor past a first key that alone joins nothing. Text typing kept apart from a link (a possessive `'s`), cut and
    /// pasted back, would otherwise join it, as GFM reads the whole. A link cut short does take the paste in, as keys
    /// typed over the selection would.
    private func keysReach(_ span: InlineSpan, pastedAt pasted: Range<Int>, in units: [UInt16]) -> Bool {
        guard let link = span.style.autolink, span.range.upperBound <= pasted.lowerBound,
              link.ownAddressScheme(showing: String(decoding: units[span.range], as: UTF16.self)) != nil,
              let first = units[pasted].firstIndex(where: { !Self.continuingPunctuation.contains($0) }) else {
            return true
        }
        if first > span.range.upperBound, !continues(span, with: first..<pasted.upperBound, in: units) {
            return false
        }
        return addressed(units, Candidate(range: span.range.lowerBound..<(first + 1), least: first + 1, joins: true), kindOf: link) != nil
    }

    /// Whether `span`, an autolink, is written bare, not in `<…>`, in the run that holds it: its own, or that of a style
    /// around it.
    private func isWrittenBare(_ span: InlineSpan, in units: [UInt16]) -> Bool {
        let shown = String(decoding: units[span.range], as: UTF16.self)
        return origins.contains { origin in
            origin.displayRange.lowerBound <= span.range.lowerBound && span.range.upperBound <= origin.displayRange.upperBound
                && origin.source.contains(shown) && !origin.source.contains("<" + shown)
        }
    }

    private func hasSource(_ span: InlineSpan) -> Bool {
        origins.contains { $0.displayRange.lowerBound <= span.range.lowerBound && span.range.upperBound <= $0.displayRange.upperBound }
    }

    /// Has the autolink over `range` of `units` written bare, as typing on joins only a link written so (where GFM wouldn't
    /// end it there, it's written in `<…>`).
    private mutating func writeBare(_ range: Range<Int>, of units: [UInt16]) {
        origins.removeAll { $0.displayRange.overlaps(range) }
        origins.append(InlineOrigin(displayRange: range, source: String(decoding: units[range], as: UTF16.self)))
        origins.sort { $0.displayRange.lowerBound < $1.displayRange.lowerBound }
    }

    /// This content as a save writes it: each autolink cut short, its text the start of the address it showed but no
    /// longer showing it, goes to the address GFM reads at the start of its own text, written bare where GFM ends it
    /// there; one whose text GFM links nothing in (`me@example.`) goes, its text written plain. Written as an inline
    /// link instead, it would keep an address its text never showed for good, and read back, no longer follow typing.
    /// The editor's view goes on showing the link as it was, which typing on follows and the next save settles again.
    ///
    /// Any other autolink whose text no longer shows its destination is left as it is, written as an inline link to its
    /// old address (`DocumentEditTests+LinkFollowing`, `DocumentEditTests+SilentChanges`).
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
                result.writeBare(span.range, of: units)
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
    /// where it goes; `nil` where it's written as it is.
    private func settledAutolink(_ number: Int, in units: [UInt16], whateverFollows: Bool = false) -> InlineSpan?? {
        let span = spans[number]
        guard span.range.upperBound <= units.count, !span.range.isEmpty, var link = span.style.autolink,
              case let shown = String(decoding: units[span.range], as: UTF16.self), link.ownAddressScheme(showing: shown) == nil else {
            return nil
        }
        let others = spans.indices.filter { $0 != number }.map { spans[$0] }
        let inside = { (edge: Int) in edge > span.range.lowerBound && edge < span.range.upperBound }
        // Cut short at its end: its text the start of the address it showed, but for punctuation typed over the rest (an
        // edit inside it is the person's), a word right after it part of what they see as the address, and text holding a
        // blank a Replace's words, which keep the link.
        let forms = [link.destination, String(link.destination.trimmingPrefix("mailto:")), String(link.destination.trimmingPrefix("http://"))]
        let kept = String(decoding: units[span.range].reversed().drop(while: Self.trailingPunctuation.contains).reversed(), as: UTF16.self)
        guard forms.contains(where: { $0.hasPrefix(kept) }), whateverFollows || !Self.isInWord(span.range.upperBound, of: units),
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
        // Over all of its text but punctuation GFM leaves off a link's end: text past an address otherwise
        // (`me@example.c+om`) is the person's, kept in the link they see.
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
        // One at a time for the first few (a `)` that closes its `(` stays), then the rest of the run at once.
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

    /// The text `span`, an autolink, takes in from `typed`: past the punctuation that continues it, the text typed
    /// against it, as far as the first blank, `<`, or non-ASCII character (text in a script written without spaces is the
    /// writer's, though GFM would take it in). `nil` where nothing was typed against it, or where another style starts or
    /// ends there, which GFM would end it at.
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

    /// What GFM leaves off the end of a bare link.
    private static let trailingPunctuation = Set("?!.,:;*_~)'\"".utf16)

    /// The punctuation already after a link that text typed past it joins it across, as GFM reads it (`.org` after
    /// `https://example.`): sentence punctuation, and what addresses hold (`/~me`, `/a_b`), not a quote, `)`, or `*`, which
    /// more likely stand apart from it.
    private static let continuingPunctuation = Set("?!.,:;_~".utf16)

    private static let pauses = Set("!,;".utf16)

    /// What a save writes escaped after a link it cuts short there, which then says nothing of what the person meant.
    private static let cutDelimiters = Set("_~".utf16)

    /// Whether `typed`, past `continuingPunctuation` alone after `span`, an autolink, may be more of it: while it's written
    /// bare, as only then does GFM read on; or, where no more of a word follows what's typed, cut short, past `cutDelimiters`
    /// alone, or in `<…>` because what follows allowed nothing else.
    private func continues(_ span: InlineSpan, with typed: Range<Int>, in units: [UInt16]) -> Bool {
        let between = units[span.range.upperBound..<typed.lowerBound]
        // Empty after a deletion, maybe at the text's end.
        guard !typed.isEmpty, between.allSatisfy(Self.continuingPunctuation.contains) else {
            return false
        }
        return isWrittenBare(span, in: units) || !Self.isInWord(typed.upperBound, of: units) && (between.allSatisfy(Self.cutDelimiters.contains)
            || needsBrackets(span, before: typed, in: units)
            || spans.firstIndex(of: span).map { settledAutolink($0, in: units, whateverFollows: true) != nil } ?? false)
    }

    /// Whether `span`, an autolink, couldn't be written bare before `typed` was typed, for what follows it. Not past a
    /// comma or the like: Chinese and Japanese have no space after one, so what's typed there is the sentence's.
    private func needsBrackets(_ span: InlineSpan, before typed: Range<Int>, in units: [UInt16]) -> Bool {
        let isPort = (0x30...0x39).contains(units[typed.lowerBound])
        guard units[span.range.upperBound..<typed.lowerBound].allSatisfy({ $0 == 0x3A ? isPort : !Self.pauses.contains($0) }) else {
            return false
        }
        let rest = units[typed.upperBound...].prefix { !Self.endsLink($0) }
        guard !spans.contains(where: { $0.range.lowerBound == rest.endIndex && $0.style == .hardBreak(.backslash) }) else {
            return true
        }
        let text = Array(units[span.range.lowerBound..<typed.lowerBound] + rest)
        let linked = 0..<span.range.count
        let content = InlineContent(text: String(decoding: text, as: UTF16.self), spans: [InlineSpan(linked, span.style)])
        return !InlineSerializer(content: content, context: .paragraph, safe: false).endsBareLink(linked, in: text)
    }

    /// Whether a word goes on at `offset`, in ASCII: other scripts may write no space after an address.
    private static func isInWord(_ offset: Int, of units: [UInt16]) -> Bool {
        guard offset < units.count, let next = Unicode.Scalar(units[offset]) else {
            return false
        }
        return next.isASCII && (next.properties.isAlphabetic || next.properties.numericType != nil)
    }

    /// Where the run of `continuingPunctuation` ending at `offset` starts.
    func reach(before offset: Int) -> Int {
        let units = text.utf16
        var index = units.index(units.startIndex, offsetBy: offset)
        var reach = offset
        while index > units.startIndex, case let previous = units.index(before: index), Self.continuingPunctuation.contains(units[previous]) {
            index = previous
            reach -= 1
        }
        return reach
    }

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

    static func isBlank(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit)?.properties.isWhitespace ?? false
    }

    /// The destination GFM gives `text` alone, as typed, when it reads as one link over all of it showing its own
    /// address, or `nil`. The form a save writes it in (`<…>`, or an inline link for a `www.` one) must read back as
    /// that link too, or the save would fall back to safe mode (`me@e_x.com`, which GFM links bare but CommonMark's `<…>`
    /// doesn't take). Never escaped: a save writes an autolink's text as it is, where an escape would be part of the
    /// address.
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

extension InlineStyle {
    /// The link, for one showing its own address.
    var autolink: LinkSpec? {
        if case .link(let link) = self, link.form == .autolink {
            return link
        }
        return nil
    }
}
