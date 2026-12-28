import Foundation
import MarkneatTestSupport
import Synchronization

@testable import MarkneatKit

/// Conflict versions held in memory: only iCloud Drive can make real ones.
final class FakeConflictVersions: ConflictVersionSource {
    fileprivate struct Version {
        let id: UUID
        let device: String?
        let data: Data
        let download: DispatchSemaphore?
    }

    private let waiting = Mutex<[Version]>([])
    /// Makes reading a version fail, as when it can't be downloaded.
    let failsReads = Mutex(false)
    fileprivate let isDownloading = Mutex(false)
    /// Keeps handing out versions once resolved, as iCloud Drive can for a moment.
    let lingers = Mutex(false)
    /// The names in the note's folder as each version was resolved.
    let filesAtResolving = Mutex<[[String]]>([])

    /// Reading it waits for `download`, which blocks only the keeper's own queue.
    func add(_ data: Data, from device: String?, after download: DispatchSemaphore? = nil) {
        waiting.withLock { $0.append(Version(id: UUID(), device: device, data: data, download: download)) }
    }

    var count: Int {
        waiting.withLock { $0.count }
    }

    func downloading() async throws {
        try await poll { self.isDownloading.withLock { $0 } }
    }

    func unresolved(of url: URL) -> [any ConflictVersion] {
        waiting.withLock { $0 }.map { FakeConflictVersion(version: $0, source: self) }
    }

    fileprivate func resolve(_ version: Version, of url: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        filesAtResolving.withLock { $0.append(names.sorted()) }
        if !lingers.withLock({ $0 }) {
            waiting.withLock { $0.removeAll { $0.id == version.id } }
        }
    }
}

private struct FakeConflictVersion: ConflictVersion {
    let version: FakeConflictVersions.Version
    let source: FakeConflictVersions

    var deviceName: String? {
        version.device
    }

    func contents() throws -> Data {
        if let download = version.download {
            source.isDownloading.withLock { $0 = true }
            _ = download.wait(timeout: .now() + 90)
        }
        if source.failsReads.withLock({ $0 }) {
            throw CocoaError(.fileReadUnknown)
        }
        return version.data
    }

    func resolve(for url: URL, presenter: any NSFilePresenter) {
        source.resolve(version, of: url)
    }
}
