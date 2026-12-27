import Foundation

/// How a `DocumentSession` reads, writes, and checks its file; tests inject failures and other apps' writes through it.
public protocol DocumentStorage: Sendable {
    func read(_ url: URL, presenter: (any NSFilePresenter)?) throws -> LoadedMarkdownFile
    /// Returns the written file's stamp. Writes only while `expectation` holds, checked under the same lock as the write,
    /// and throws `MarkdownFileError.changedOnDisk` otherwise.
    func write(
        _ text: [UInt8],
        as form: MarkdownFileForm,
        to url: URL,
        presenter: (any NSFilePresenter)?,
        expecting expectation: WriteExpectation
    ) throws -> FileStamp?
    /// The file's stamp now, or `nil` when there's no file.
    func stamp(of url: URL) -> FileStamp?
}

/// Reads and writes through `MarkdownFileStore`: coordinated, keeping the file's line endings and metadata, and its encoding
/// while that can hold the text (`MarkdownFileForm.holding`).
public struct FileSystemDocumentStorage: DocumentStorage {
    private let keys: NoteKeyring?

    /// Locked notes open with `keys`, and stay locked without.
    public init(keys: NoteKeyring? = nil) {
        self.keys = keys
    }

    public func read(_ url: URL, presenter: (any NSFilePresenter)?) throws -> LoadedMarkdownFile {
        try MarkdownFileStore.read(url, keys: keys, filePresenter: presenter)
    }

    public func write(
        _ text: [UInt8],
        as form: MarkdownFileForm,
        to url: URL,
        presenter: (any NSFilePresenter)?,
        expecting expectation: WriteExpectation
    ) throws -> FileStamp? {
        // A deleted note may have gone with its folder.
        if expectation == .missing {
            try CoordinatedFiles.makeFolder(MarkdownFileStore.writeTarget(for: url).deletingLastPathComponent())
        }
        return try MarkdownFileStore.write(text, as: form.holding(text), to: url, filePresenter: presenter, expecting: expectation)
    }

    public func stamp(of url: URL) -> FileStamp? {
        FileStamp.of(url)
    }
}

/// How long autosave waits after typing pauses.
public enum AutosavePolicy {
    static let smallFileBytes = 1_000_000
    static let largeFileBytes = 100_000_000

    /// 1 s for files up to 1 MB, rising linearly to 10 s at 100 MB, so a pause in typing doesn't rewrite a huge file
    /// every second.
    public static func delay(forByteCount count: Int) -> Duration {
        let clamped = min(max(count, smallFileBytes), largeFileBytes)
        let fraction = Double(clamped - smallFileBytes) / Double(largeFileBytes - smallFileBytes)
        return .milliseconds(Int((1_000 + 9_000 * fraction).rounded()))
    }

    /// The longest steady typing can hold off a save: five pauses' worth. Without it, someone who never stops for a
    /// second would never be saved, and a crash would lose everything since they started.
    public static func maximumDelay(forByteCount count: Int) -> Duration {
        delay(forByteCount: count) * 5
    }
}
