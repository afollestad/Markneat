import Foundation

/// Line-level checks shared by the gap scanner and the chunk splitter. They work on raw bytes, before and without a
/// parse, so they stay conservative: when in doubt, a line counts as content.
enum LineClassifier {
    static func isBlank(_ line: ArraySlice<UInt8>) -> Bool {
        line.allSatisfy(isSpaceOrNewline)
    }

    /// Whether a line holds nothing but container syntax (`>` markers and list markers) and whitespace, like the `-` of an
    /// item whose content starts on the next line, or a `>` separating two paragraphs of a quote. Such lines belong to
    /// the trivia between leaves rather than becoming raw blocks.
    static func isContainerOnly(_ line: ArraySlice<UInt8>) -> Bool {
        var rest = line[...]
        while true {
            rest = rest.drop(while: isSpaceOrNewline)
            guard let first = rest.first else {
                return true
            }
            if first == UInt8(ascii: ">") {
                rest = rest.dropFirst()
                continue
            }
            guard let afterMarker = listMarkerEnd(rest) else {
                return false
            }
            rest = afterTaskBox(afterMarker.drop(while: isSpaceOrNewline)) ?? afterMarker
        }
    }

    /// Whether a line is a list item's marker alone (container syntax that includes a marker), like the `-` above an
    /// item whose content starts on the next line.
    static func isMarkerOnly(_ line: ArraySlice<UInt8>) -> Bool {
        isContainerOnly(line) && !strippingQuotePrefix(line).allSatisfy(isSpaceOrNewline)
    }

    /// The bytes after a task box (`[ ]`, `[x]`, or `[X]`) followed by whitespace or the line end. Read in place, with
    /// no array made: saves ask this of every list item's line.
    private static func afterTaskBox(_ line: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        let start = line.startIndex
        guard line.count >= 3, line[start] == UInt8(ascii: "["), line[start + 2] == UInt8(ascii: "]") else {
            return nil
        }
        let mark = line[start + 1]
        guard mark == UInt8(ascii: " ") || mark == UInt8(ascii: "x") || mark == UInt8(ascii: "X") else {
            return nil
        }
        let rest = line.dropFirst(3)
        return rest.first.map(isSpaceOrNewline) ?? true ? rest : nil
    }

    /// The bytes after a list marker (`-`, `*`, `+`, or `1.`/`1)`) that's followed by whitespace or the line end, or
    /// `nil` when `line` doesn't start with one.
    static func listMarkerEnd(_ line: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        guard let first = line.first else {
            return nil
        }
        var rest = line
        if first == UInt8(ascii: "-") || first == UInt8(ascii: "*") || first == UInt8(ascii: "+") {
            rest = rest.dropFirst()
        } else {
            let digits = rest.prefix { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
            guard (1...9).contains(digits.count) else {
                return nil
            }
            rest = rest.dropFirst(digits.count)
            guard let delimiter = rest.first, delimiter == UInt8(ascii: ".") || delimiter == UInt8(ascii: ")") else {
                return nil
            }
            rest = rest.dropFirst()
        }
        guard rest.first.map(isSpaceOrNewline) ?? true else {
            return nil
        }
        return rest
    }

    /// The marker that ends an HTML block starting with `line`, for the kinds that run until one (`<pre>` to
    /// `</pre>`, `<!--` to `-->`, and so on: CommonMark's types 1 to 5); `nil` for one that ends at a blank line.
    static func htmlBlockEndMarker(_ line: ArraySlice<UInt8>) -> [UInt8]? {
        let lowered = Array(String(utf8: line.drop(while: isSpaceOrNewline).prefix(12)).lowercased().utf8)
        // Type 1 only for these exact tag names: `<preview>` is an ordinary tag, running to a blank line.
        for name in ["script", "pre", "style", "textarea"] where lowered.starts(with: Array("<\(name)".utf8)) {
            let after = lowered.dropFirst(name.utf8.count + 1).first
            if after == nil || after == UInt8(ascii: ">") || after.map(isSpaceOrNewline) == true {
                return Array("</\(name)>".utf8)
            }
        }
        let starts: [(prefix: String, end: String)] = [("<!--", "-->"), ("<?", "?>"), ("<![cdata[", "]]>")]
        for start in starts where lowered.starts(with: Array(start.prefix.utf8)) {
            return Array(start.end.utf8)
        }
        if lowered.count >= 3, lowered[0] == UInt8(ascii: "<"), lowered[1] == UInt8(ascii: "!"),
           (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(lowered[2]) {
            return Array(">".utf8)
        }
        return nil
    }

    /// Whether a line past its containers' prefixes is a setext heading's underline: `=`s or `-`s alone.
    static func isSetextUnderline(_ line: ArraySlice<UInt8>) -> Bool {
        let marks = line.drop(while: isSpaceOrNewline)
        guard let marker = marks.first, marker == UInt8(ascii: "=") || marker == UInt8(ascii: "-") else {
            return false
        }
        return marks.drop { $0 == marker }.allSatisfy(isSpaceOrNewline)
    }

    static func isSpaceOrNewline(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    /// A line with its leading spaces and `>` markers removed, as a reference definition inside a quote is written.
    static func strippingQuotePrefix(_ line: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var rest = line
        while let first = rest.first, first == 32 || first == 9 || first == UInt8(ascii: ">") {
            rest = rest.dropFirst()
        }
        return rest
    }
}
