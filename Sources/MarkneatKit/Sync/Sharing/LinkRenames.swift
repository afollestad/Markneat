import Foundation

/// What a note's links to local files were called (`SharedMedia.Link.name`) before Markneat wrote them anew, as what they
/// lead to was renamed, moved or copied: each stays whosever it was (`SharedLinks`).
struct LinkRenames: Equatable, Sendable {
    /// What each link now called this was, itself too where one may have been called so already.
    private(set) var former: [String: Set<String>] = [:]
    /// Names whose links were all written anew.
    private var gone: Set<String> = []

    init() {}

    /// Those of Markneat's own rewrite, as it made them: read back out of the text, what only looks like a link there can come
    /// or go with one, and pair the rest wrongly.
    init(_ renames: [MarkdownReferences.Rename]) {
        self.init(renames.map { (SharedMedia.name(of: $0.old), SharedMedia.name(of: $0.new)) })
    }

    /// `nil` when more changed from `base` to `edited` than where links lead, so nothing pairs them.
    init?(ifOnlyLinksChangedFrom base: [UInt8], to edited: [UInt8]) {
        let (old, new) = (Self.parts(base), Self.parts(edited))
        guard old.rest == new.rest else {
            return nil
        }
        self.init(Array(zip(old.links, new.links)))
    }

    private init(_ links: [(old: String?, new: String?)]) {
        let before = Set(links.compactMap(\.old))
        for case let (old?, new?) in links {
            former[new, default: before.contains(new) ? [] : [new]].insert(old)
        }
        former = former.filter { $0.value != [$0.key] }
        gone = before.subtracting(links.compactMap(\.new))
    }

    /// Follows these with `next`.
    mutating func add(_ next: LinkRenames) {
        let earlier = next.former.mapValues { names in
            Set(names.flatMap { former[$0] ?? (gone.contains($0) ? [] : [$0]) })
        }
        former = former.filter { !next.gone.contains($0.key) }.merging(earlier) { $1 }
        gone.formUnion(next.gone)
    }

    /// `text`'s links by name, `nil` for one to no local file, and the text around them.
    private static func parts(_ text: [UInt8]) -> (links: [String?], rest: [Substring]) {
        let text = String(utf8: text)
        var (links, rest): ([String?], [Substring]) = ([], [])
        var end = text.startIndex
        for link in MarkdownReferences.candidates(in: text, wiki: true) {
            links.append(link.syntax == .wiki ? nil : SharedMedia.name(of: link.destination))
            var before = text[end..<link.range.lowerBound]
            end = link.range.upperBound
            // A rewrite adds quotes to an HTML value whose new path needs them.
            if case .html(let quote?) = link.syntax {
                if before.last == quote {
                    before.removeLast()
                }
                if text[end...].first == quote {
                    end = text.index(after: end)
                }
            }
            rest.append(before)
        }
        return (links, rest + [text[end...]])
    }
}
