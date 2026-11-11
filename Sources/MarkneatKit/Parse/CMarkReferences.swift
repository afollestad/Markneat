import cmark_gfm
import Foundation

/// A link reference definition (`[label]: destination "title"`) as cmark parsed it.
struct ParsedDefinition: Equatable {
    /// The label as written between its brackets.
    var label: String
    /// `nil` when cmark accepted the syntax but not the label (whitespace only), so nothing can refer to it.
    var definition: ReferenceTable.Definition?
    /// The definition's text as cmark saw it (container prefixes removed), through its line ending.
    var source: [UInt8]
}

/// Reads reference definitions with cmark's own parser, so labels, destinations, and titles match what cmark resolves
/// links against.
enum CMarkReferences {
    /// The definitions `content` (lines joined by `\n`) starts with, read the way cmark strips them from the start of a
    /// paragraph; empty when it starts with anything else.
    static func leadingDefinitions(in content: ArraySlice<UInt8>) -> [ParsedDefinition] {
        // cmark's paragraph content ends every line with its newline, and its destination scan needs one to stop at.
        (content + [10]).withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                return []
            }
            let mem = cmark_get_default_mem_allocator()
            var definitions: [ParsedDefinition] = []
            var offset = 0
            while offset < buffer.count, buffer[offset] == UInt8(ascii: "["), let refmap = cmark_reference_map_new(mem) {
                defer { cmark_map_free(refmap) }
                var chunk = cmark_chunk(data: UnsafeMutablePointer(mutating: base + offset), len: bufsize_t(buffer.count - offset), alloc: 0)
                let length = Int(cmark_parse_reference_inline(mem, &chunk, refmap))
                guard length > 0 else {
                    break
                }
                definitions.append(ParsedDefinition(
                    label: label(in: buffer, at: offset),
                    definition: refmap.pointee.refs.map(definition(of:)),
                    source: Array(buffer[offset..<offset + length])
                ))
                offset += length
            }
            return definitions
        }
    }

    /// Adds the definitions in `source` to `refmap`, for an inline parse to resolve links against.
    static func add(_ source: [UInt8], to refmap: UnsafeMutablePointer<cmark_map>) {
        source.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                return
            }
            var chunk = cmark_chunk(data: UnsafeMutablePointer(mutating: base), len: bufsize_t(buffer.count), alloc: 0)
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
