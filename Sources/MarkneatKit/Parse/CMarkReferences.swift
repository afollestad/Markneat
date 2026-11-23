import cmark_gfm
import Foundation

/// A link reference definition (`[label]: destination "title"`) as cmark parsed it.
struct ParsedDefinition: Equatable {
    /// The label between its brackets, as cmark reads it (a NUL as U+FFFD, `CMarkInput`).
    var label: String
    /// `nil` when cmark accepted the syntax but not the label (whitespace only), so nothing can refer to it.
    var definition: ReferenceTable.Definition?
    /// The definition's text as written (container prefixes removed, a NUL kept), through its line ending.
    var source: [UInt8]
}

/// Reads reference definitions with cmark's own parser, so labels, destinations, and titles match what cmark resolves
/// links against.
///
/// cmark's scanners write a NUL just past the end of the text they're handed (and put the byte back after), so it gets a
/// copy of its own with a spare NUL past the length it's told: never the caller's array, which the write would run off
/// the end of, and which other threads may be reading.
enum CMarkReferences {
    /// The definitions `content` (lines joined by `\n`) starts with, read the way cmark strips them from the start of a
    /// paragraph; empty when it starts with anything else.
    static func leadingDefinitions(in content: ArraySlice<UInt8>) -> [ParsedDefinition] {
        // cmark's paragraph content ends every line with its newline, and its destination scan needs one to stop at.
        let input = CMarkInput(content + [10])
        var bytes = input.bytes + [0]
        return bytes.withUnsafeMutableBufferPointer { storage in
            guard let base = storage.baseAddress else {
                return []
            }
            let buffer = UnsafeBufferPointer(start: base, count: storage.count - 1)
            let mem = cmark_get_default_mem_allocator()
            var definitions: [ParsedDefinition] = []
            var offset = 0
            while offset < buffer.count, buffer[offset] == UInt8(ascii: "["), let refmap = cmark_reference_map_new(mem) {
                defer { cmark_map_free(refmap) }
                var chunk = cmark_chunk(data: base + offset, len: bufsize_t(buffer.count - offset), alloc: 0)
                let length = Int(cmark_parse_reference_inline(mem, &chunk, refmap))
                guard length > 0 else {
                    break
                }
                definitions.append(ParsedDefinition(
                    label: label(in: buffer, at: offset),
                    definition: refmap.pointee.refs.map(definition(of:)),
                    source: Array(input.original(offset..<offset + length))
                ))
                offset += length
            }
            return definitions
        }
    }

    /// Adds the definitions in `source` to `refmap`, for an inline parse to resolve links against.
    static func add(_ source: [UInt8], to refmap: UnsafeMutablePointer<cmark_map>) {
        var bytes = CMarkInput(source).bytes + [0]
        bytes.withUnsafeMutableBufferPointer { storage in
            guard let base = storage.baseAddress else {
                return
            }
            var chunk = cmark_chunk(data: base, len: bufsize_t(storage.count - 1), alloc: 0)
            _ = cmark_parse_reference_inline(refmap.pointee.mem, &chunk, refmap)
        }
    }

    private static func definition(of entry: UnsafeMutablePointer<cmark_map_entry>) -> ReferenceTable.Definition {
        // A reference map's entries are `cmark_reference`s, whose first field is the entry.
        let reference = UnsafeMutableRawPointer(entry).assumingMemoryBound(to: cmark_reference.self).pointee
        let title = string(reference.title)
        return ReferenceTable.Definition(destination: string(reference.url), title: title.isEmpty ? nil : title)
    }

    private static func string(_ chunk: cmark_chunk) -> String {
        guard let data = chunk.data, chunk.len > 0 else {
            return ""
        }
        return String(utf8: UnsafeBufferPointer(start: data, count: Int(chunk.len)))
    }

    /// The label between the `[` at `start` and its closing `]`, skipping escaped brackets.
    private static func label(in buffer: UnsafeBufferPointer<UInt8>, at start: Int) -> String {
        var index = start + 1
        while index < buffer.count, buffer[index] != UInt8(ascii: "]") {
            index += buffer[index] == UInt8(ascii: "\\") ? 2 : 1
        }
        return String(utf8: buffer[(start + 1)..<min(index, buffer.count)])
    }
}
