import Foundation

/// Finds the versions of a note iCloud Drive keeps out of sight: when two devices edit a file at once, one version becomes
/// the file, and the other waits here until an app resolves it.
public protocol ConflictVersionSource: Sendable {
    func unresolved(of url: URL) -> [any ConflictVersion]
}

public protocol ConflictVersion {
    /// The device that saved it.
    var deviceName: String? { get }
    /// The file's bytes, a locked note's still sealed.
    func contents() throws -> Data
    /// Has iCloud Drive drop it, on every device.
    func resolve(for url: URL, presenter: any NSFilePresenter)
}

public struct SystemConflictVersions: ConflictVersionSource {
    public init() {}

    public func unresolved(of url: URL) -> [any ConflictVersion] {
        guard FileManager.default.isUbiquitousItem(at: url) else {
            return []
        }
        return (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map(SystemConflictVersion.init)
    }
}

private struct SystemConflictVersion: ConflictVersion {
    let version: NSFileVersion

    var deviceName: String? {
        version.localizedNameOfSavingComputer
    }

    /// Coordinated, which downloads a version that isn't here yet.
    func contents() throws -> Data {
        try CoordinatedFiles.read(version.url)
    }

    /// Not a write `.forDeleting`, which tells presenters that the note itself is going.
    func resolve(for url: URL, presenter: any NSFilePresenter) {
        try? MarkdownFileStore.coordinatedWrite(url, options: .contentIndependentMetadataOnly, filePresenter: presenter) { _ in
            version.isResolved = true
            try version.remove()
        }
    }
}

/// Saves a session's conflict versions beside its note, on a queue of its own: a version may have to download, which
/// mustn't hold up the saves on `DocumentFileAgent`'s.
actor ConflictVersionKeeper {
    struct Result: Sendable {
        /// Where the versions are, those another device saved first included.
        var copies: [URL] = []
        /// Why one couldn't be saved.
        var failure: String?
    }

    private let queue = DispatchSerialQueue(label: "com.afollestad.markneat.conflict-versions")
    private let source: any ConflictVersionSource

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(source: any ConflictVersionSource) {
        self.source = source
    }

    /// Resolves each version only once its text is in a file of its own: until then iCloud Drive may hold the only copy.
    func keep(presenter: DocumentFilePresenter) -> Result {
        var result = Result()
        let found = source.unresolved(of: presenter.state.snapshot.url).map { version in
            (version, contents: Swift.Result { try version.contents() })
        }
        // Reading them may have taken a download. Left unresolved, those of a note closed or locked meanwhile are found, and
        // told of, when it next opens.
        let state = presenter.state.snapshot
        guard state.showsNote else {
            return result
        }
        for (version, contents) in found {
            do {
                let data = try contents.get()
                // iCloud Drive tells of this device's version before putting the other one in the note, whose text is
                // then the version's own, and about to go.
                guard let copy = try Self.save(data, from: version.deviceName, beside: state.url) else {
                    continue
                }
                // Comparing it with copies already there can download those.
                guard presenter.state.snapshot.showsNote else {
                    return result
                }
                result.copies.append(copy)
                version.resolve(for: state.url, presenter: presenter)
            } catch {
                result.failure = error.localizedDescription
            }
        }
        return result
    }

    /// The file beside the note that holds `data`, or `nil` when the note itself does.
    private static func save(_ data: Data, from device: String?, beside url: URL) throws -> URL? {
        let digest = SyncDigest.of(data)
        guard SyncDigest.ofFile(url) != digest else {
            return nil
        }
        let label = SyncFileWriter.conflictLabel(from: device)
        if let copy = SyncFileWriter.copy(of: digest, beside: url, labeled: label) {
            return copy
        }
        let stem = SyncFileWriter.copyStem(url.deletingPathExtension().lastPathComponent, labeled: label, pathExtension: url.pathExtension)
        let copy = FileNames.unique(stem: stem, pathExtension: url.pathExtension, in: url.deletingLastPathComponent())
        try CoordinatedFiles.write(data, to: copy, creating: true)
        return copy
    }
}
