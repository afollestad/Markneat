import Foundation

/// The HTML tags in inline content, whose letters show nothing unless the tag shows as text (code, a tag Markneat
/// doesn't render), so the text matched to its source (`InlineSourceMap`) passes over them, or tells them apart.
struct InlineTagScanner {
    private let scalars: [UInt32]

    private enum Found {
        /// A tag, ending just before this index.
        case tag(end: Int)
        /// No tag here; the search goes on from this index.
        case none(resume: Int)
        /// A tag left open to the end: none can close after it, so the search stops.
        case unclosed
    }

    /// For each scalar of `scalars`, just past the `>` of the tag whose `<` it is, or 0, found in one pass: an open or
    /// closing tag (a letter, then letters, digits or `-`, then a space, `/>` or `>`, which leaves out autolinks) with
    /// its quoted values passed over. Comments aren't looked for: the view shows them as text. A tag whose `>` never comes
    /// ends the search, so the pass stays linear.
    static func tagEnds(in scalars: [UInt32]) -> [Int] {
        let scanner = InlineTagScanner(scalars: scalars)
        var tags = [Int](repeating: 0, count: scalars.count)
        var index = 0
        while index < scalars.count {
            guard scalars[index] == 0x3C else {
                index += 1
                continue
            }
            switch scanner.tag(at: index) {
            case .tag(let end):
                tags[index] = end
                index = end
            case .none(let resume):
                index = resume
            case .unclosed:
                return tags
            }
        }
        return tags
    }

    private func value(_ index: Int) -> UInt32? {
        index < scalars.count ? scalars[index] : nil
    }

    private func isLetter(_ scalar: UInt32?) -> Bool {
        scalar.map { (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) } ?? false
    }

    /// The tag whose `<` is at `start`.
    private func tag(at start: Int) -> Found {
        var position = start + 1
        if value(position) == 0x2F {
            position += 1
        }
        guard isLetter(value(position)) else {
            return .none(resume: start + 1)
        }
        while let scalar = value(position), isLetter(scalar) || (0x30...0x39).contains(scalar) || scalar == 0x2D {
            position += 1
        }
        // A `/` only as `/>`: `<me/you@example.com>` is an address.
        guard let after = value(position), [0x20, 0x09, 0x0A, 0x3E].contains(after) || after == 0x2F && value(position + 1) == 0x3E else {
            return .none(resume: start + 1)
        }
        return end(from: position)
    }

    /// The `>` closing a tag, past quoted values; a `<` outside them means none was a tag, and the search resumes there.
    private func end(from start: Int) -> Found {
        var quote: UInt32?
        for position in start..<scalars.count {
            let scalar = scalars[position]
            if let open = quote {
                quote = scalar == open ? nil : open
            } else if scalar == 0x22 || scalar == 0x27 {
                quote = scalar
            } else if scalar == 0x3E {
                return .tag(end: position + 1)
            } else if scalar == 0x3C {
                return .none(resume: position)
            }
        }
        return .unclosed
    }
}
