extension InputRules {
    /// The run of backticks on the last line of `units` that no other of its length closes; not one before a blank, which
    /// people type as itself. Those in `written`, which the file has as text or in code, neither open nor close any.
    static func openCode(in units: ArraySlice<UInt16>, leavingOut written: [Range<Int>]) -> Range<Int>? {
        let (backtick, letter): (UInt16, UInt16) = (0x60, 0x61)
        var units = units
        for range in written {
            for index in range.clamped(to: units.indices) where units[index] == backtick {
                units[index] = letter
            }
        }
        var position = units.lastIndex(of: 0x2028).map { $0 + 1 } ?? units.startIndex
        var open: Range<Int>?
        while let start = units[position...].firstIndex(of: backtick) {
            let end = units[start...].firstIndex { $0 != backtick } ?? units.endIndex
            position = end
            if let run = open {
                open = run.count == end - start ? nil : run
            } else if end == units.endIndex || !InlineContent.isBlank(units[end]) {
                open = start..<end
            }
        }
        return open
    }
}
