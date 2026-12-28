import Foundation
import ImageIO
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

extension ImageTests {
    /// Each side is fine alone.
    @Test
    func anImageOfTooManyPixelsIsntRead() throws {
        #expect(try ImageReads.bitmap(blankPNG(width: 4_000, height: 3_000))?.size == CGSize(width: 4_000, height: 3_000))
        #expect(ImageReads.bitmap(try blankPNG(width: 19_866, height: 28_087)) != nil, "An A0 drawing scanned at 600 dpi")
        let large = try blankPNG(width: 30_000, height: 30_000)
        #expect(ImageReads.bitmap(large) == nil)
        #expect(ImageReads.isBitmap(try #require(CGImageSourceCreateWithData(large as CFData, nil))), "Not a vector image to try next")
    }

    /// ImageIO holds these more than once as it decodes them.
    @Test
    func anImageHeldMoreThanOnceCountsSo() throws {
        let size = { (data: Data) in
            ImageReads.pixelSize(try #require(CGImageSourceCreateWithData(data as CFData, nil)))
        }
        #expect(try size(blankWebP(width: 8_000, height: 6_000)) == CGSize(width: 8_000, height: 6_000))
        #expect(try size(blankWebP(width: 16_000, height: 16_000)) == nil)
        #expect(try size(#require(Data(base64Encoded: "/wr6PxkIgQAA")) + Data(count: 64)) == CGSize(width: 2_048, height: 2_048))
        #expect(try size(#require(Data(base64Encoded: "/wr8PyEDCIEAAA==")) + Data(count: 64)) == nil, "A JPEG XL, 10,240 pixels a side")
        let radiance = { (side: Int) in
            Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(side) +X \(side)\n".utf8) + Data(count: 4_096)
        }
        #expect(try size(radiance(5_000)) == CGSize(width: 5_000, height: 5_000))
        #expect(try size(radiance(11_000)) == nil)
        let png = try blankPNG(width: 22_000, height: 22_000)
        #expect(try size(png) == CGSize(width: 22_000, height: 22_000))
        #expect(try size(animated(png)) == nil)
    }

    /// `png` as an animation of its one frame: `acTL`, then `fcTL`, before its pixels.
    private func animated(_ png: Data) throws -> Data {
        let start = try #require(png.range(of: Data("IDAT".utf8))).lowerBound - 4
        let control = chunk("acTL", bytes(1) + bytes(0))
        let frame = chunk("fcTL", bytes(0) + png[16..<24] + bytes(0) + bytes(0) + Data([0, 1, 0, 10, 0, 0]))
        return png[..<start] + control + frame + png[start...]
    }

    private func chunk(_ name: String, _ body: Data) -> Data {
        let named = Data(name.utf8) + body
        let crc = named.reduce(UInt32.max) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { crc, _ in crc >> 1 ^ (crc & 1 == 1 ? 0xEDB8_8320 : 0) }
        }
        return bytes(UInt32(body.count)) + named + bytes(~crc)
    }

    private func bytes(_ number: UInt32) -> Data {
        withUnsafeBytes(of: number.bigEndian) { Data($0) }
    }

    /// A lossless WebP of one color, whose five codes of one symbol each take no bits for a pixel. Padded, as ImageIO reads
    /// no large size from a file too small for it.
    private func blankWebP(width: Int, height: Int) -> Data {
        let sides = UInt32(width - 1) | UInt32(height - 1) << 14
        let little = { (number: UInt32) in withUnsafeBytes(of: number.littleEndian) { Data($0) } }
        let body = Data([0x2F]) + little(sides) + Data([0x88, 0x88, 0x08]) + Data(count: 20_000)
        let image = Data("VP8L".utf8) + little(UInt32(body.count)) + body
        return Data("RIFF".utf8) + little(UInt32(4 + image.count)) + Data("WEBP".utf8) + image
    }

    @Test
    func aDeviceWithLessMemoryReadsSmallerImages() {
        let gigabyte: UInt64 = 1 << 30
        #expect(ImageReads.decodedLimit(memory: 64 * gigabyte) > 14_031 * 19_843 * 4, "An A3 page at 1,200 dpi")
        #expect(ImageReads.decodedLimit(memory: 64 * gigabyte) < 2_000_000_000)
        #expect(ImageReads.decodedLimit(memory: gigabyte) > 8_064 * 6_048 * 4, "A watch shows an iPhone's largest photo")
        #expect(ImageReads.decodedLimit(memory: gigabyte) < 300_000_000)
    }
}
