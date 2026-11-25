import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Copies that report their bytes as they go and stop part way through a file (`CoordinatedFiles.copy(_:to:progress:)`),
/// as images brought into a document from a slow volume do.
struct CopyProgressTests {
    /// Bytes copied, chunk by chunk, where the volume can't clone the file.
    @Test
    func aCopyCountsItsBytes() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let source = folder.url.appendingPathComponent("large.bin")
        let bytes = Data((0..<(16 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try bytes.write(to: source)
        let reports = Mutex(0)
        let progress = CopyProgress { reports.withLock { $0 += 1 } }
        progress.expect(Int64(bytes.count))
        let destination = folder.url.appendingPathComponent("copy.bin")

        try CoordinatedFiles.copy(source, to: destination, progress: progress, clones: false)
        #expect(progress.takeReport() == (Int64(bytes.count), Int64(bytes.count)))
        #expect(reports.withLock { $0 } > 0)
        #expect(try Data(contentsOf: destination) == bytes)
    }

    /// Cancelled part way through a file, a copy stops at its next chunk and leaves no partial copy.
    @Test
    func aCancelledCopyStopsPartWayAndLeavesNothing() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let source = folder.url.appendingPathComponent("large.bin")
        let size = 64 << 20
        try Data(count: size).write(to: source)
        let cancelling = Mutex<CopyProgress?>(nil)
        let progress = CopyProgress { cancelling.withLock { $0?.cancel() } }
        cancelling.withLock { $0 = progress }
        let destination = folder.url.appendingPathComponent("copy.bin")

        #expect(throws: CocoaError(.userCancelled)) {
            try CoordinatedFiles.copy(source, to: destination, progress: progress, clones: false)
        }
        #expect(progress.takeReport().copied < Int64(size))
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        cancelling.withLock { $0 = nil }

        // Cancelled before it starts, it copies nothing.
        #expect(throws: CocoaError(.userCancelled)) {
            try CoordinatedFiles.copy(source, to: destination, progress: progress)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    /// A copy never writes over, nor takes away, a file at its destination.
    @Test
    func aCopyLeavesAFileInItsWay() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let source = try folder.write("new", to: "new.txt")
        let destination = try folder.write("there", to: "there.txt")
        #expect(throws: (any Error).self) {
            try CoordinatedFiles.copy(source, to: destination, progress: CopyProgress(), clones: false)
        }
        #expect(throws: (any Error).self) {
            try CoordinatedFiles.copy(source, to: destination, progress: CopyProgress())
        }
        #expect(try String(contentsOf: destination, encoding: .utf8) == "there")
    }
}
