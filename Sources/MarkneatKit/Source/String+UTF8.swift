import Foundation

public extension String {
    /// Decodes UTF-8, replacing any invalid sequence with U+FFFD. Markneat's own buffers are valid UTF-8 cut only at
    /// ASCII bytes (line starts, brackets, pipes), so nothing is replaced there and a failable initializer would only add
    /// unreachable failure paths; for a file that isn't UTF-8 at all, `TextDecoder`'s last resort, replacing is the
    /// point.
    init<Bytes: Collection<UInt8>>(utf8 bytes: Bytes) {
        self.init(decoding: bytes, as: UTF8.self)
    }
}
