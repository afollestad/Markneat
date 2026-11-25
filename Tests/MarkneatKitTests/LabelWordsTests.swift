import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The byte checks a label defined or undefined reads leaves through (`LabelWords`, `ByteScan`), against plain ones:
/// read eight bytes at a time, they must never pass over a leaf that holds a label's words, nor a `[` or a byte past
/// ASCII, at any place or length.
struct LabelWordsTests {
    /// Bytes that differ from letters or `[` by their `0x20` bit, which the eight-byte checks fold together.
    private static let alphabet = Array("abcABC@`[{ \t\\]".utf8)

    @Test
    func aLeafHoldingALabelsWordsIsNeverPassedOver() throws {
        var generator = SeededGenerator(seed: 0x1ABE1)
        for _ in 0..<20_000 {
            let labels = Set((0..<Int.random(in: 1...3, using: &generator)).map { _ in
                (0..<Int.random(in: 1...3, using: &generator)).map { _ in
                    String((0..<Int.random(in: 1...4, using: &generator)).map { _ in "abc@`{".randomElement(using: &generator)! })
                }.joined(separator: " ")
            })
            let bytes = (0..<Int.random(in: 0...40, using: &generator)).map { _ in Self.alphabet.randomElement(using: &generator)! }
            let words = try #require(LabelWords(labels))
            let held = labels.contains { label in
                label.utf8.split(separator: UInt8(ascii: " ")).allSatisfy { Self.holds(Array($0), in: bytes) }
            }
            let mayBeNamed = bytes.withUnsafeBufferPointer { words.mayBeNamed(in: $0) }
            #expect(mayBeNamed == held, "\(labels) in \(String(utf8: bytes))")
        }
    }

    @Test
    func aBracketOrAByteBeyondASCIIIsNeverPassedOver() {
        var generator = SeededGenerator(seed: 0x5CA4)
        let bytes: [UInt8] = [0, 1, 0x5A, 0x5B, 0x5C, 0x7B, 0x7F, 0x80, 0xDB, 0xFF, 0x61]
        for _ in 0..<20_000 {
            let leaf = (0..<Int.random(in: 0...40, using: &generator)).map { _ in
                // Mostly plain letters, so leaves without a bracket or a wide byte come up too.
                Int.random(in: 0..<4, using: &generator) == 0 ? bytes.randomElement(using: &generator)! : 0x61
            }
            let scan = leaf.withUnsafeBufferPointer { ByteScan($0) }
            #expect(scan.holdsBracket == leaf.contains(UInt8(ascii: "[")), "\(leaf)")
            #expect(scan.isPlainASCII == leaf.allSatisfy { $0 != 0 && $0 < 0x80 }, "\(leaf)")
        }
    }

    /// More labels than are looked for word by word leave leaves to be read whole.
    @Test
    func tooManyLabelsAreLeftToReading() {
        let labels = Set((0...LabelWords.maximumLabels).map { "label \($0)" })
        #expect(LabelWords(labels) == nil)
        #expect(LabelWords(Set(labels.dropFirst())) != nil)
    }

    private static func holds(_ word: [UInt8], in bytes: [UInt8]) -> Bool {
        let lowered = bytes.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 32 : $0 }
        return word.count <= lowered.count && (0...(lowered.count - word.count)).contains { Array(lowered[$0..<($0 + word.count)]) == word }
    }
}
