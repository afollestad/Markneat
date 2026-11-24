import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A plain-text run's untouched ends after an edit inside it (`InlineOrigin.keptEnds`), which a long paragraph's
/// keystroke works out from the whole run.
struct InlineOriginTests {
    /// A run written from pieces whose meaning is known (a letter, a backslash escape, an entity, an `&…;` that isn't
    /// one, a character outside the BMP) aligns with the text it shows at each piece's end, and keeps, after an edit
    /// anywhere, the longest start and end a scan over every boundary keeps.
    @Test
    func keptEndsMatchAScanOverEveryBoundary() {
        // Each piece's source, what it shows, and the literal character it's written as, if it's one.
        let pieces: [Piece] = [
            Piece("a", "a", "a"), Piece("b", "b", "b"), Piece(" ", " ", " "), Piece("\\*", "*", nil), Piece("&amp;", "&", nil),
            Piece("&#65;", "A", nil), Piece("𝒜", "𝒜", "𝒜"), Piece("é", "é", "é"), Piece(".", ".", ".")
        ]
        var generator = SeededGenerator(seed: 0xE4D5)
        for step in 0..<400 {
            var chosen: [Piece] = []
            for _ in 0..<Int.random(in: 1..<80, using: &generator) {
                // Or characters written as themselves that could have been more: `\` before a letter, an `&…;` naming no
                // entity.
                switch Int.random(in: 0..<12, using: &generator) {
                case 10:
                    chosen += [Piece("\\", "\\", "\\"), Piece("q", "q", "q")]
                case 11:
                    chosen += [Piece("&", "&", "&"), Piece("z", "z", "z"), Piece("z", "z", "z"), Piece(";", ";", ";")]
                default:
                    chosen.append(pieces[Int.random(in: 0..<pieces.count, using: &generator)])
                }
            }
            if chosen.last?.source == " " {
                chosen.append(pieces[0])
            }
            let source = chosen.map(\.source).joined()
            let shown = chosen.map(\.shows).joined()
            var boundaries = [Boundary(shown: 0, source: 0)]
            for piece in chosen {
                let last = boundaries[boundaries.count - 1]
                boundaries[boundaries.count - 1].literal = piece.literal
                boundaries.append(Boundary(shown: last.shown + piece.shows.utf16.count, source: last.source + piece.source.unicodeScalars.count))
            }
            let aligned = InlineOrigin.alignment(source: source, shown: shown)
            #expect(aligned?.map(\.shown) == boundaries.map(\.shown), "step \(step)")
            let scalars = source.unicodeScalars
            #expect(aligned?.map { scalars.distance(from: scalars.startIndex, to: $0.source) } == boundaries.map(\.source), "step \(step)")
            #expect(aligned?.map(\.literal) == boundaries.map(\.literal), "step \(step)")

            // An edit between two characters: some typed, some deleted, or both.
            var characters = Array(shown.unicodeScalars)
            let place = Int.random(in: 0...characters.count, using: &generator)
            let deleted = Int.random(in: 0...min(3, characters.count - place), using: &generator)
            characters.replaceSubrange(place..<(place + deleted), with: Array("xy".unicodeScalars.prefix(Int.random(in: 0...2, using: &generator))))
            let edited = String(String.UnicodeScalarView(characters))
            for ends in [InlineOrigin.Ends.both, .start, .end] {
                let kept = InlineOrigin.keptEnds(source: source, shown: shown, edited: edited, ends: ends)
                let scanned = Self.scannedEnds(source: source, shown: shown, edited: edited, ends: ends, boundaries: boundaries)
                #expect(kept.map(\.displayRange) == scanned.map(\.range), "step \(step) \(ends)")
                #expect(kept.map(\.source) == scanned.map(\.source), "step \(step) \(ends)")
            }
        }
    }

    /// `keptEnds` with each end found by a scan over `boundaries` from its far side.
    private static func scannedEnds(
        source: String,
        shown: String,
        edited: String,
        ends: InlineOrigin.Ends,
        boundaries: [Boundary]
    ) -> [(range: Range<Int>, source: String)] {
        let old = Array(shown.utf16)
        let new = Array(edited.utf16)
        let prefix = ends == .end ? 0 : zip(old, new).prefix { $0 == $1 }.count
        let suffix = ends == .start ? 0 : zip(old.reversed(), new.reversed()).prefix(min(old.count, new.count) - prefix).prefix { $0 == $1 }.count
        guard prefix > 0 || suffix > 0 else {
            return []
        }
        let scalars = Array(source.unicodeScalars)
        func text(_ range: Range<Int>) -> String {
            String(String.UnicodeScalarView(scalars[range]))
        }
        var kept: [(range: Range<Int>, source: String)] = []
        if let start = boundaries.indices.last(where: { $0 > 0 && boundaries[$0].shown <= prefix && boundaries[$0 - 1].literal != "\\" }) {
            kept.append((0..<boundaries[start].shown, text(0..<boundaries[start].source)))
        }
        if let end = boundaries.indices.first(where: { $0 < boundaries.count - 1 && boundaries[$0].shown >= old.count - suffix }) {
            let length = old.count - boundaries[end].shown
            kept.append(((new.count - length)..<new.count, text(boundaries[end].source..<scalars.count)))
        }
        return kept
    }

    /// A piece of a run's source, what it shows, and the character it's written as, where it's one.
    private struct Piece {
        let source: String
        let shows: String
        let literal: Unicode.Scalar?

        init(_ source: String, _ shows: String, _ literal: Unicode.Scalar?) {
            self.source = source
            self.shows = shows
            self.literal = literal
        }
    }

    /// Where a piece ends: in the text shown, in UTF-16 units, and in the source, in scalars, with the character the
    /// next piece is written as, where it's one.
    private struct Boundary {
        let shown: Int
        let source: Int
        var literal: Unicode.Scalar?
    }
}
