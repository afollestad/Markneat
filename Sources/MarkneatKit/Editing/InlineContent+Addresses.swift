import Foundation

/// Text that is an address by itself, and links dropped for one being put right.
extension InlineContent {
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

    /// Drops those of `reached`, links of `content` that following what was `typed` left as they were, that it leaves the
    /// address of, for the finished one to link by itself.
    mutating func dropLinks(of content: InlineContent, amid reached: [Int], typed: Range<Int>, in units: [UInt16]) {
        for index in reached.reversed() where spans[index] == content.spans[index]
            && content.leavesAddress(spans[index], typed: typed, in: units) && content.linksAgain(spans[index], typed: typed, in: units) {
            spans.remove(at: index)
        }
    }

    /// Whether the address over `span` and what was `typed` against it links by itself: `span` is written bare, or, as it may
    /// have been in `<…>`, nothing around it would be read into the address (`Jon<jon@x.example>`).
    private func linksAgain(_ span: InlineSpan, typed: Range<Int>, in units: [UInt16]) -> Bool {
        let range = min(typed.lowerBound, span.range.lowerBound)..<max(typed.upperBound, span.range.upperBound)
        // As plain text pasted at the end of a bold one.
        guard !isParted(range) else {
            return false
        }
        guard !isWrittenBare(span, in: units) else {
            return true
        }
        guard let link = span.style.autolink else {
            return false
        }
        let shown = String(decoding: units[span.range], as: UTF16.self)
        let isEmail = link.destination.hasPrefix("mailto:")
        let kind: InlineSerializer.BareLink = isEmail ? .address : link.destination.hasPrefix("http://" + shown) ? .www : .url
        let previous = range.lowerBound > 0 ? String(decoding: units[(range.lowerBound - 1)..<range.lowerBound], as: UTF16.self).last : nil
        // Typed right before a web address's end, its scheme or `www.` tells where it starts (`completesAddress`).
        let isWebStart = typed.upperBound == span.range.lowerBound && !isEmail
        return (isWebStart || kind.starts(after: previous)) && endsBare(span, over: range, before: typed, in: units)
    }

    /// Whether `typed` goes on from the start of its address that's left of `span`, as when an email's domain is put right:
    /// joining nothing until the whole is an address again, it would leave the link over that, going to the old one.
    /// Other words put in the address's place keep the link, as does an address no more of one is typed after (`'s`), and
    /// one GFM never links bare (`obsidian://`). The same for an address's start typed right before the rest of it.
    private func leavesAddress(_ span: InlineSpan, typed: Range<Int>, in units: [UInt16]) -> Bool {
        let isBefore = !typed.isEmpty && typed.upperBound == span.range.lowerBound
        guard isBefore || typed.lowerBound >= span.range.upperBound, let link = span.style.autolink else {
            return false
        }
        // Not `x.example`, left of `http://x.example`, which wouldn't link.
        let forms = Self.forms(of: link).filter { Self.ownAddress($0) != nil }
        guard !forms.isEmpty else {
            return false
        }
        guard !isBefore else {
            return completesAddress(span, link, typed: typed, in: units)
        }
        guard let first = units[typed].first(where: { !Self.continuingPunctuation.contains($0) }),
              Self.addressCharacters.contains(first) || first == 0x2F && !link.destination.hasPrefix("mailto:") else {
            return false
        }
        let shown = units[span.range]
        let text = String(decoding: shown, as: UTF16.self)
        guard link.ownAddressScheme(showing: text) == nil else {
            return false
        }
        // An email's name may be another too, but a handle (`@jon`) is put in its place. The last character may be the first
        // typed over the rest, selected, which the link took in.
        return link.destination.hasPrefix("mailto:") && text.contains("@") && !text.hasPrefix("@") && !text.contains(where: \.isWhitespace)
            || Self.starts(forms, shown) || shown.count > 1 && Self.starts(forms, shown.dropLast())
    }

    /// Whether `shown`, less the punctuation at its end, is the start of one of `forms`, or all of it.
    static func starts(_ forms: [String], _ shown: ArraySlice<UInt16>) -> Bool {
        let kept = String(decoding: shown.reversed().drop(while: trailingPunctuation.contains).reversed(), as: UTF16.self)
        return forms.contains { $0.hasPrefix(kept) }
    }

    /// `link`'s address as text may show it.
    static func forms(of link: LinkSpec) -> [String] {
        [link.destination, String(link.destination.trimmingPrefix("mailto:")), String(link.destination.trimmingPrefix("http://"))]
    }

    /// Whether what `typed` ends, right before `span`, reads with its text, no address by itself, as one. Not
    /// where a style around either parts them, or where the text is another put in the address's place.
    private func completesAddress(_ span: InlineSpan, _ link: LinkSpec, typed: Range<Int>, in units: [UInt16]) -> Bool {
        let start = units[..<typed.upperBound].lastIndex(where: Self.endsLink).map { $0 + 1 } ?? 0
        guard start < typed.upperBound, case let rest = String(decoding: units[span.range], as: UTF16.self),
              link.destination.hasSuffix(rest),
              // An address by itself, it may be getting a word before it, its blank yet to come.
              Self.ownAddress(rest) == nil,
              !isParted(start..<span.range.upperBound) else {
            return false
        }
        let word = String(decoding: units[start..<span.range.upperBound], as: UTF16.self)
        let read = InlineParser.parse(Array(word.utf8), references: ReferenceTable())
        return read.text == word && read.spans.contains { found in
            let shown = String(decoding: units[(start + found.range.lowerBound)..<span.range.upperBound], as: UTF16.self)
            return found.range.lowerBound < typed.upperBound - start && found.range.upperBound == read.length
                && found.style.autolink?.ownAddressScheme(showing: shown) != nil
        }
    }

    /// Whether a style other than a link starts or ends inside `range`, which GFM ends an address at.
    private func isParted(_ range: Range<Int>) -> Bool {
        spans.contains { span in
            !span.style.isLink && [span.range.lowerBound, span.range.upperBound].contains { $0 > range.lowerBound && $0 < range.upperBound }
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

    /// What an address goes on with past `continuingPunctuation`, as GFM reads one.
    private static let addressCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@+-".utf16)
}
