import Foundation

extension DocumentText {
    /// Where a match must sit among a word's letters, digits, and underscores.
    public enum WordMatch: Sendable {
        case anywhere
        case wordStart
        case wholeWord
    }

    /// Every match for `target`, block by block. A cancelled task stops at the next block, with what it found so far.
    public func matches(of target: String, options: NSString.CompareOptions = .literal, word: WordMatch = .anywhere) -> [NSRange] {
        guard !target.isEmpty else {
            return []
        }
        var matches: [NSRange] = []
        var start = 0
        for leaf in 0..<document.leaves.count {
            if Task.isCancelled {
                break
            }
            let string = text(ofLeaf: leaf) as NSString
            var rest = NSRange(location: 0, length: string.length)
            while case let found = string.range(of: target, options: options, range: rest), found.location != NSNotFound {
                if Self.sits(found, in: string, as: word) {
                    matches.append(NSRange(location: start + found.location, length: found.length))
                }
                rest = NSRange(location: NSMaxRange(found), length: string.length - NSMaxRange(found))
            }
            start += string.length + 1
        }
        return matches
    }

    private static func sits(_ found: NSRange, in string: NSString, as word: WordMatch) -> Bool {
        // As UIKit's find reads them: `user_id` one word, `can't` two; a surrogate half (most often an emoji) a letter.
        func isWordUnit(at index: Int) -> Bool {
            guard index >= 0, index < string.length else {
                return false
            }
            let unit = string.character(at: index)
            return unit == 0x5F || (Unicode.Scalar(unit).map(CharacterSet.alphanumerics.contains) ?? true)
        }
        switch word {
        case .anywhere:
            return true
        case .wordStart:
            return !isWordUnit(at: found.location - 1)
        case .wholeWord:
            return !isWordUnit(at: found.location - 1) && !isWordUnit(at: NSMaxRange(found))
        }
    }
}
