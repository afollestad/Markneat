import CoreGraphics
import Foundation

/// A sketch's strokes, kept inside its PNG so it reopens to edit while every other app shows the PNG as it is.
///
/// They sit in a private ancillary chunk, `skCH`, before the first `IDAT`, which is as far as `payload(in:)` reads. Its
/// name marks it unsafe to copy, so an editor that changes the pixels drops it and the file reads as a plain image
/// rather than reopening strokes that no longer match.
public enum SketchChunk {
    /// What a sketch keeps: its canvas, in points, and its drawing, which only the apps' drawing code reads.
    public struct Payload: Equatable, Sendable {
        public let canvasSize: CGSize
        public let drawing: Data

        public init(canvasSize: CGSize, drawing: Data) {
            self.canvasSize = canvasSize
            self.drawing = drawing
        }
    }

    /// The longest side of a sketch's canvas, in points: drawn at 2×, a longer side would decode downsampled.
    public static let maxCanvasSide: CGFloat = 1_600

    private static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    private static let type = Data("skCH".utf8)
    private static let imageData = Data("IDAT".utf8)
    private static let version: UInt8 = 1

    /// `png` carrying `payload` in place of any it carried; `nil` when `png` isn't a PNG or `payload` isn't a sketch's.
    public static func embedding(_ payload: Payload, in png: Data) -> Data? {
        let png = rebased(png)
        guard let body = encoded(payload), let chunks = chunks(of: png), let first = chunks.last, first.type == imageData else {
            return nil
        }
        var result = signature
        for chunk in chunks.dropLast() where chunk.type != type {
            result.append(png[chunk.start..<chunk.end])
        }
        let typed = type + body
        result.append(contentsOf: bigEndian(UInt32(body.count)))
        result.append(typed)
        result.append(contentsOf: bigEndian(crc32(typed)))
        result.append(png[first.start...])
        return result
    }

    /// The sketch `png` carries, or `nil` for any other image.
    public static func payload(in png: Data) -> Payload? {
        guard let body = body(in: png), let canvasSize = canvasSize(in: body) else {
            return nil
        }
        return Payload(canvasSize: canvasSize, drawing: Data(body.dropFirst(headerSize)))
    }

    /// Whether `png` carries a sketch, without copying its drawing out.
    public static func contains(_ png: Data) -> Bool {
        body(in: png).flatMap(canvasSize(in:)) != nil
    }

    private static let headerSize = 5

    private static func body(in png: Data) -> Data? {
        let png = rebased(png)
        guard let chunk = chunks(of: png)?.last(where: { $0.type == type }) else {
            return nil
        }
        return png[chunk.dataStart..<chunk.dataEnd]
    }

    private static func encoded(_ payload: Payload) -> Data? {
        let width = payload.canvasSize.width.rounded(), height = payload.canvasSize.height.rounded()
        guard width >= 1, height >= 1, width <= maxCanvasSide, height <= maxCanvasSide, !payload.drawing.isEmpty else {
            return nil
        }
        return Data([version] + bigEndian16(UInt16(width)) + bigEndian16(UInt16(height))) + payload.drawing
    }

    /// The canvas `body`'s header gives, when it's a sketch's with a drawing after it.
    private static func canvasSize(in body: Data) -> CGSize? {
        let start = body.startIndex
        guard body.count > headerSize, body[start] == version else {
            return nil
        }
        let width = CGFloat(UInt16(body[start + 1]) << 8 | UInt16(body[start + 2]))
        let height = CGFloat(UInt16(body[start + 3]) << 8 | UInt16(body[start + 4]))
        guard width >= 1, height >= 1, width <= maxCanvasSide, height <= maxCanvasSide else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    /// `png`'s chunks up to and including the first `IDAT`, or `nil` when it isn't a PNG, a length runs past its end, or
    /// a sketch chunk fails its CRC. Only those are checked: the rest are copied as they are, and a CRC over a single
    /// `IDAT` holding an optimized PNG's whole image would cost every load. `png` starts at index 0.
    private static func chunks(of png: Data) -> [Chunk]? {
        guard png.count > signature.count, png.prefix(signature.count) == signature else {
            return nil
        }
        var chunks: [Chunk] = []
        var offset = signature.count
        while png.count - offset >= 12 {
            let length = word(in: png, at: offset)
            // Compared as `UInt64`: on a watch's 32-bit `Int`, a hostile length added to an offset would trap.
            guard UInt64(length) <= UInt64(png.count - offset - 12) else {
                return nil
            }
            let dataStart = offset + 8
            let dataEnd = dataStart + Int(length)
            if png[(offset + 4)..<dataStart] == type, crc32(png[(offset + 4)..<dataEnd]) != word(in: png, at: dataEnd) {
                return nil
            }
            let chunk = Chunk(type: png[(offset + 4)..<dataStart], start: offset, dataStart: dataStart, dataEnd: dataEnd)
            chunks.append(chunk)
            if chunk.type == imageData {
                return chunks
            }
            offset = chunk.end
        }
        return nil
    }

    /// `data` indexed from 0, copied only when it's a slice.
    private static func rebased(_ data: Data) -> Data {
        data.startIndex == 0 ? data : Data(data)
    }

    private static func word(in data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16 | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    private static func bigEndian16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    private static func crc32(_ bytes: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private struct Chunk {
    let type: Data
    let start: Int
    let dataStart: Int
    let dataEnd: Int

    var end: Int {
        dataEnd + 4
    }
}
