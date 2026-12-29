import Foundation

extension InlineSerializer {
    /// The web addresses in plain text that GFM links as typed, where a `\` escaping one's characters (`/~me`), or syntax
    /// written right after it, would become part of it: the save would no longer read back, and fall back to escaping the
    /// whole paragraph. Not an email's, which GFM finds in what the text shows, nor one that runs on into markup typed as text
    /// (`href="https://…">Home`).
    func typedAddresses(in text: [UInt16], outside origins: [InlineOrigin]) -> [Atom] {
        guard !safe, Self.mayHoldAddress(content.text) else {
            return []
        }
        var isHeld = Array(repeating: false, count: text.count + 1)
        var hasEdge = isHeld
        for range in origins.map(\.displayRange) {
            isHeld.replaceSubrange(range, with: repeatElement(true, count: range.count))
        }
        for range in content.spans.map(\.range) {
            (hasEdge[range.lowerBound], hasEdge[range.upperBound]) = (true, true)
        }
        // Read once: each read copies the index.
        let spans = spans
        // Those kept as they are in the file go unread: a paragraph can hold thousands.
        let words = text.indices.split { Self.endsWord(text[$0]) || spans.standsForItself(at: $0) }.filter { isHeld[$0].contains(false) }
        return words.flatMap { addresses(in: $0.startIndex..<$0.endIndex, of: text) }.filter { address in
            !isHeld[address.range].contains(true) && !hasEdge[(address.range.lowerBound + 1)..<address.range.upperBound].contains(true)
        }
    }

    /// The addresses GFM links in `word`, unless it can be written as any other text. Where one would run on into what
    /// follows, it's written as a link that holds.
    private func addresses(in word: Range<Int>, of text: [UInt16]) -> [Atom] {
        let shown = Self.string(text, word)
        guard Self.mayHoldAddress(shown), changesAsText(word, in: text) else {
            return []
        }
        let read = InlineParser.parse(Array(shown.utf8), references: ReferenceTable())
        guard read.text == shown else {
            return []
        }
        return read.spans.compactMap { span in
            var range = (word.lowerBound + span.range.lowerBound)..<(word.lowerBound + span.range.upperBound)
            let address = Self.string(text, range)
            guard let link = span.style.autolink, InlineContent.ownAddress(address) == link.destination,
                  !link.destination.hasPrefix("mailto:"), !address.contains(where: { $0 == "\"" || $0 == ">" }) else {
                return nil
            }
            // Saved while it's being typed (`/~`, `/a_`): GFM leaves these off its end by itself, and written bare, it takes in
            // what's typed next. Not in a style, whose end one could read as.
            let whole = range.lowerBound..<word.upperBound
            if range != whole, text[range.upperBound..<word.upperBound].allSatisfy({ $0 == 0x5F || $0 == 0x7E }), endsBareLink(whole, in: text),
               !content.spans.contains(where: { $0.style.isEmphasisLike && $0.range.overlaps(whole) }) {
                range = whole
            }
            return Atom(
                range: range,
                markdown: endsBareLink(range, in: text) ? Self.string(text, range) : Self.linkHoldingAnywhere(address, destination: link.destination),
                bareLink: link.destination == address ? .url : .www
            )
        }
    }

    private static func mayHoldAddress(_ text: String) -> Bool {
        text.contains("://") || text.contains("www.")
    }

    /// Whether `word`, written as any other text, would be escaped, or be followed by syntax an address could take in.
    private func changesAsText(_ word: Range<Int>, in text: [UInt16]) -> Bool {
        let shown = Self.string(text, word)
        let after = word.upperBound < text.count ? Self.character(text, word.upperBound) : nil
        let before = word.lowerBound > 0 ? Self.character(text, word.lowerBound - 1) : nil
        return after == "<" || writesBackslashBreak(at: word.upperBound, in: text) || spans.standsForItself(at: word.upperBound)
            || MarkdownEscaper.escapeInline(Substring(shown), before: before, after: after, safe: false) != shown
    }

    /// Whether `unit` is a `<`, which ends an address, or a blank: GFM runs one on past a no-break space, which nobody means.
    private static func endsWord(_ unit: UInt16) -> Bool {
        unit < 0x80 ? unit <= 0x20 || unit == 0x3C : Unicode.Scalar(unit)?.properties.isWhitespace ?? false
    }
}
