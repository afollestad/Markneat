import Foundation
import Synchronization

@testable import MarkneatKit

/// Real files, with writes that can be made to fail.
final class FlakyStorage: DocumentStorage {
    let failsWrites = Mutex(false)
    private let base = FileSystemDocumentStorage()

    func read(_ url: URL, presenter: (any NSFilePresenter)?) throws -> LoadedMarkdownFile {
        try base.read(url, presenter: presenter)
    }

    func write(
        _ text: [UInt8],
        as form: MarkdownFileForm,
        to url: URL,
        presenter: (any NSFilePresenter)?,
        expecting expectation: WriteExpectation
    ) throws -> FileStamp? {
        if failsWrites.withLock({ $0 }) {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        return try base.write(text, as: form, to: url, presenter: presenter, expecting: expectation)
    }

    func stamp(of url: URL) -> FileStamp? {
        base.stamp(of: url)
    }
}

/// Real files whose writes land with a whole-second modification time, as on HFS+ or exFAT.
final class CoarseClockStorage: DocumentStorage {
    private let base: FileSystemDocumentStorage

    init(keys: NoteKeyring? = nil) {
        base = FileSystemDocumentStorage(keys: keys)
    }

    func read(_ url: URL, presenter: (any NSFilePresenter)?) throws -> LoadedMarkdownFile {
        try base.read(url, presenter: presenter)
    }

    func write(
        _ text: [UInt8],
        as form: MarkdownFileForm,
        to url: URL,
        presenter: (any NSFilePresenter)?,
        expecting expectation: WriteExpectation
    ) throws -> FileStamp? {
        _ = try base.write(text, as: form, to: url, presenter: presenter, expecting: expectation)
        try Self.coarsen(url)
        return FileStamp.of(url)
    }

    func stamp(of url: URL) -> FileStamp? {
        base.stamp(of: url)
    }

    /// Cuts the modification time of the file at `url` to its whole second.
    static func coarsen(_ url: URL) throws {
        let path = MarkdownFileStore.writeTarget(for: url).path
        let modified = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date ?? Date()
        let whole = Date(timeIntervalSinceReferenceDate: modified.timeIntervalSinceReferenceDate.rounded(.down))
        try FileManager.default.setAttributes([.modificationDate: whole], ofItemAtPath: path)
    }
}

/// Files in memory, which no file presenter hears about: a test decides exactly when a session learns of another app's
/// write, by calling the agent itself.
final class InMemoryStorage: DocumentStorage {
    private struct File {
        var bytes: [UInt8]
        var version: Int
    }

    private let files = Mutex<[String: File]>([:])
    private let versions = Mutex(0)
    /// Runs as a write begins, holding the file as another app's write or delete would just before Markneat's.
    let beforeWrite = Mutex<(@Sendable () -> Void)?>(nil)
    /// Makes reads fail, as for a file another app turned into binary data.
    let failsReads = Mutex(false)
    /// What reads say keeps the file from being saved, as for one another app made read-only.
    let readsAs = Mutex<ReadOnlyReason?>(nil)
    /// Runs as a stamp is taken, the first step of every disk check, to hold a check open.
    let beforeStamp = Mutex<(@Sendable () -> Void)?>(nil)
    /// Counts stamps taken: one per disk check.
    let stamps = Mutex(0)

    /// Writes as another app would.
    func put(_ text: String, at url: URL) {
        let version = nextVersion()
        files.withLock { $0[url.path] = File(bytes: Array(text.utf8), version: version) }
    }

    func text(at url: URL) -> String? {
        files.withLock { $0[url.path] }.map { String(utf8: $0.bytes) }
    }

    func remove(at url: URL) {
        files.withLock { $0[url.path] = nil }
    }

    /// Renames, keeping the stamp, as a file system does.
    func move(from url: URL, to destination: URL) {
        files.withLock { files in
            files[destination.path] = files.removeValue(forKey: url.path)
        }
    }

    func read(_ url: URL, presenter: (any NSFilePresenter)?) throws -> LoadedMarkdownFile {
        guard !failsReads.withLock({ $0 }), let file = files.withLock({ $0[url.path] }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return LoadedMarkdownFile(
            source: SourceBuffer(bytes: file.bytes),
            form: MarkdownFileForm(encoding: .utf8(byteOrderMark: false)),
            readOnlyReason: readsAs.withLock { $0 },
            stamp: Self.stamp(file)
        )
    }

    func write(
        _ text: [UInt8],
        as form: MarkdownFileForm,
        to url: URL,
        presenter: (any NSFilePresenter)?,
        expecting expectation: WriteExpectation
    ) throws -> FileStamp? {
        beforeWrite.withLock { $0 }?()
        let file = File(bytes: text, version: nextVersion())
        try files.withLock { files in
            guard expectation.holds(for: files[url.path].map(Self.stamp)) else {
                throw MarkdownFileError.changedOnDisk
            }
            files[url.path] = file
        }
        return Self.stamp(file)
    }

    func stamp(of url: URL) -> FileStamp? {
        beforeStamp.withLock { $0 }?()
        stamps.withLock { $0 += 1 }
        return files.withLock { $0[url.path] }.map(Self.stamp)
    }

    private func nextVersion() -> Int {
        versions.withLock { version in
            version += 1
            return version
        }
    }

    private static func stamp(_ file: File) -> FileStamp {
        FileStamp(modified: Date(timeIntervalSince1970: Double(file.version)), size: file.bytes.count)
    }
}

extension MarkdownDocument {
    /// Replaces the text of the paragraph after the title.
    mutating func setBody(_ text: String) {
        replaceContent(at: 1, with: .inline(InlineContent(plain: text)))
    }
}

extension DocumentSession {
    func bodyText(at index: Int) -> String? {
        document.map { PlainTextProjection.text(of: $0.content(at: index)) }
    }
}

extension SaveOutcome {
    var isSkipped: Bool {
        if case .skipped = self {
            return true
        }
        return false
    }
}
