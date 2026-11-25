import Foundation

/// The words of normalized labels, which a leaf naming one holds in its bytes, so a label defined or undefined reads
/// only the leaves that may name it: re-reading each of 113,000 paragraphs holding a bracket took 240 ms a keystroke.
///
/// Only a leaf of ASCII bytes can be told this way: case folding takes the Kelvin sign, `ſ`, and ligatures to ASCII,
/// and a NUL reads as U+FFFD, so any other may name a label it doesn't spell. An ASCII leaf's brackets fold to lowercase
/// ASCII, and a word (no blank inside) never spans the line ending a container's prefix follows.
struct LabelWords {
    private struct Label {
        var words: [[UInt8]]
        /// The longest word's index, looked for first: the one that rules out the most leaves.
        var longest: Int
    }

    /// The most labels looked for this way: each takes a pass over every bracketed leaf, where reading the leaf takes
    /// one for all of them (deleting 200 definitions at once took 90 times as long looked for one by one).
    static let maximumLabels = 8

    /// Each ASCII label's; a label that isn't ASCII no ASCII leaf names.
    private let labels: [Label]

    /// `nil` for more than `maximumLabels` labels, which leaves are read for instead.
    init?(_ labels: Set<String>) {
        guard labels.count <= Self.maximumLabels else {
            return nil
        }
        self.labels = labels.filter { $0.utf8.allSatisfy { $0 < 0x80 } }.compactMap { label in
            let words = label.utf8.split(separator: UInt8(ascii: " ")).map(Array.init)
            guard let longest = words.indices.max(by: { words[$0].count < words[$1].count }) else {
                return nil
            }
            return Label(words: words, longest: longest)
        }
    }

    /// Whether leaf `bytes`, ASCII without a NUL (`ByteScan.isPlainASCII`), may name a label: they hold its words.
    func mayBeNamed(in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        labels.contains { label in
            Self.holds(label.words[label.longest], in: bytes)
                && label.words.indices.allSatisfy { $0 == label.longest || Self.holds(label.words[$0], in: bytes) }
        }
    }

    /// Whether `bytes` hold `word` (lowercase) in either case. Eight places at a time, it finds where the word's first
    /// two bytes are (alike but for their `0x20` bit, a few more) and compares the word only there: comparing it at each
    /// of its first letter's places took 2.4 ms a keystroke over 10 MB of paragraphs whose words share their first
    /// letters.
    private static func holds(_ word: [UInt8], in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let first = word.first, let base = UnsafeRawPointer(bytes.baseAddress), word.count <= bytes.count else {
            return word.isEmpty
        }
        let cases = ByteScan.ones &* 0x20
        let firsts = ByteScan.ones &* UInt64(first | 0x20)
        let seconds = ByteScan.ones &* UInt64((word.count > 1 ? word[1] : first) | 0x20)
        // The last place the word could start.
        let last = bytes.count - word.count
        var offset = 0
        while offset + 9 <= bytes.count, offset <= last {
            var starts = ByteScan.zeros((base.loadUnaligned(fromByteOffset: offset, as: UInt64.self) | cases) ^ firsts)
            if word.count > 1 {
                starts &= ByteScan.zeros((base.loadUnaligned(fromByteOffset: offset + 1, as: UInt64.self) | cases) ^ seconds)
            }
            while starts != 0 {
                // Little-endian: the lowest set bit is the earliest place's.
                let start = offset + starts.trailingZeroBitCount / 8
                if start <= last, matches(word, at: start, in: bytes) {
                    return true
                }
                starts &= starts - 1
            }
            offset += 8
        }
        while offset <= last {
            if matches(word, at: offset, in: bytes) {
                return true
            }
            offset += 1
        }
        return false
    }

    private static func matches(_ word: [UInt8], at start: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        for index in word.indices where lowercased(bytes[start + index]) != word[index] {
            return false
        }
        return true
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") ? byte + 32 : byte
    }
}

/// Whether a leaf's bytes hold a `[`, and whether they're ASCII without a NUL (`LabelWords`), read eight at a time in
/// one pass: a label defined or undefined reads every leaf of the file this way.
struct ByteScan {
    static let ones: UInt64 = 0x0101_0101_0101_0101
    static let highs: UInt64 = 0x8080_8080_8080_8080
    private static let lows: UInt64 = 0x7F7F_7F7F_7F7F_7F7F

    private(set) var holdsBracket = false
    private(set) var isPlainASCII = true

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        guard let base = UnsafeRawPointer(bytes.baseAddress) else {
            return
        }
        let brackets = Self.ones &* UInt64(UInt8(ascii: "["))
        var wide: UInt64 = 0
        var bracket: UInt64 = 0
        var offset = 0
        while offset + 8 <= bytes.count {
            let word = base.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            wide |= word | Self.zeros(word)
            bracket |= Self.zeros(word ^ brackets)
            offset += 8
        }
        while offset < bytes.count {
            let byte = bytes[offset]
            wide |= byte == 0 || byte >= 0x80 ? Self.highs : 0
            bracket |= byte == UInt8(ascii: "[") ? Self.highs : 0
            offset += 1
        }
        holdsBracket = bracket != 0
        isPlainASCII = wide & Self.highs == 0
    }

    /// Each zero byte of `word` as its high bit, and nothing else: no borrow runs from one byte into the next.
    static func zeros(_ word: UInt64) -> UInt64 {
        ~(((word & lows) &+ lows) | word | lows)
    }
}
