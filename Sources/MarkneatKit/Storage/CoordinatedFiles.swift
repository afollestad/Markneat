import Foundation

/// Moves, copies, writes, and deletes through `NSFileCoordinator`, so file presenters follow: a `DocumentSession` whose file (or a
/// folder above it) is renamed or moved keeps saving to the new place, and one whose file is deleted stops saving.
///
/// Every move or delete Markneat makes of a workspace's files goes through here. Without coordination a session hears
/// of a move only after it happened, so a save in between finds the file gone, and other apps' presenters never hear.
enum CoordinatedFiles {
    /// Moves `source` to `destination`, a name nothing else holds.
    ///
    /// A rename that changes only letter case goes through a hidden temporary name: on a case-insensitive volume the
    /// destination is the source itself, and file coordination neither moves presenters nor treats it as a move.
    ///
    /// With `progress`, a move to another volume, which copies, copies file by file (`FolderCopier`), counting its bytes
    /// and stopping between files, as long as `progress` isn't committed, once it's cancelled; only then is the original
    /// removed. Either way the move commits `progress` before it's made, throwing `CancellationError` once it's cancelled.
    /// `acrossVolumes` is for tests, which have one volume.
    static func move(_ source: URL, to destination: URL, progress: CopyProgress? = nil, acrossVolumes: Bool? = nil) throws {
        let sameFolder = source.deletingLastPathComponent().standardizedFileURL == destination.deletingLastPathComponent().standardizedFileURL
        let sameName = source.lastPathComponent.caseInsensitiveCompare(destination.lastPathComponent) == .orderedSame
        guard sameFolder, sameName, source.lastPathComponent != destination.lastPathComponent else {
            if let progress, acrossVolumes ?? !sharesVolume(source, destination.deletingLastPathComponent()) {
                return try moveOnce(source, to: destination) { origin, target in
                    try copyAcrossVolumes(origin, to: target, progress: progress)
                }
            }
            guard progress?.commit() != false else {
                throw CancellationError()
            }
            return try moveOnce(source, to: destination)
        }
        // Short, so a name near the 255-byte limit still has room for it.
        let temporary = source.deletingLastPathComponent().appendingPathComponent("\(temporaryPrefix)\(UUID().uuidString)")
        try moveOnce(source, to: temporary)
        do {
            try moveOnce(temporary, to: destination)
        } catch {
            try? moveOnce(temporary, to: source)
            throw error
        }
    }

    /// Starts the hidden name a case-only rename passes through, which sessions don't report as their URL.
    static let temporaryPrefix = ".markneat-rename-"

    /// Whether `item` and `folder` are on the same volume, past symbolic links (a folder linked in from another disk),
    /// so a move between them is a rename; `true` where either can't say, as `FileManager` copies across volumes itself.
    static func sharesVolume(_ item: URL, _ folder: URL) -> Bool {
        let volumes = [item.deletingLastPathComponent(), folder].map {
            (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        guard let first = volumes[0], let second = volumes[1] else {
            return true
        }
        return first.isEqual(second)
    }

    /// Moves `origin` to another volume's `target`, inside the move's coordination: copies it there (a folder file by
    /// file, everything in it, its symbolic links as written), commits `progress`, then removes the original. Cancelled
    /// before it commits, the copy goes and the original stays; once the original can't all be removed (a file locked in
    /// it), the copy stays too, so nothing is lost.
    private static func copyAcrossVolumes(_ origin: URL, to target: URL, progress: CopyProgress) throws {
        let size = (try? origin.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        do {
            try copyCounting(origin, to: target, progress: progress, reaimsLinks: false) {
                progress.advance(by: Int64(size))
            }
        } catch {
            throw progress.isCancelled ? CancellationError() : error
        }
        try FileManager.default.removeItem(at: origin)
    }

    /// Copies `origin`, a file, or a folder with everything in it, file by file (`FolderCopier`), counting its bytes on
    /// `progress`, then commits that; cancelled first, it removes the copy and throws `CancellationError`. A file's
    /// bytes are counted done (`counted`) before it commits; a folder commits before its folders' attributes go on, as
    /// one that can't be written to would keep the copy from being removed.
    private static func copyCounting(
        _ origin: URL,
        to target: URL,
        progress: CopyProgress,
        clones: Bool = true,
        reaimsLinks: Bool = true,
        counted: () -> Void
    ) throws {
        let values = try? origin.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values?.isDirectory == true, values?.isSymbolicLink != true {
            let inventory = try FolderCopier.scan(origin, contents: .everything) { progress.isCancelled }
            try FolderCopier.copy(
                inventory, from: origin, into: target, progress: progress, coordinates: false, reaimsLinks: reaimsLinks, commits: true
            )
            return
        }
        try copyFile(origin, to: target, progress: progress, clones: clones)
        counted()
        guard progress.commit() else {
            try? FileManager.default.removeItem(at: target)
            throw CancellationError()
        }
    }

    private static func moveOnce(
        _ source: URL,
        to destination: URL,
        by move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    ) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: (any Error)?
        coordinator.coordinate(
            writingItemAt: source,
            options: .forMoving,
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinationError
        ) { origin, target in
            do {
                coordinator.item(at: origin, willMoveTo: target)
                try move(origin, target)
                coordinator.item(at: origin, didMoveTo: target)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError {
            throw error
        }
    }

    /// Copies `source` to `destination`, a name nothing else holds. With `progress`, it counts the bytes copied there
    /// and stops, throwing `CocoaError(.userCancelled)` and leaving no partial copy, once it's cancelled; `clones` is
    /// for tests, to copy a file's bytes where the volume would clone it at once. With `committing`, which is called
    /// once the file's bytes are all counted, the copy then commits `progress` (`copyCounting`).
    static func copy(
        _ source: URL,
        to destination: URL,
        progress: CopyProgress? = nil,
        clones: Bool = true,
        committing: (() -> Void)? = nil
    ) throws {
        let coordinator = NSFileCoordinator()
        guard progress?.waits(in: coordinator) ?? true else {
            throw CocoaError(.userCancelled)
        }
        defer { _ = progress?.waits(in: nil) }
        var coordinationError: NSError?
        var copyError: (any Error)?
        coordinator.coordinate(
            readingItemAt: source,
            options: [],
            writingItemAt: destination,
            options: .forReplacing,
            error: &coordinationError
        ) { origin, target in
            do {
                if let progress, let committing {
                    try copyCounting(origin, to: target, progress: progress, clones: clones, counted: committing)
                } else if let progress {
                    try copyFile(origin, to: target, progress: progress, clones: clones)
                } else {
                    try FileManager.default.copyItem(at: origin, to: target)
                }
            } catch {
                copyError = error
            }
        }
        // A copy made before the cancel reached it is the caller's to take back (`AssetImporter.discard`), as one that
        // finished just before the cancel is: thrown here, it would be left behind.
        if let error = coordinationError ?? copyError {
            throw progress?.isCancelled == true ? CocoaError(.userCancelled) : error
        }
    }

    /// `url`'s bytes, read whole; `progress` stops the wait for it, as `copy(_:to:progress:)`'s.
    static func read(_ url: URL, progress: CopyProgress? = nil) throws -> Data {
        let coordinator = NSFileCoordinator()
        guard progress?.waits(in: coordinator) ?? true else {
            throw CocoaError(.userCancelled)
        }
        defer { _ = progress?.waits(in: nil) }
        var coordinationError: NSError?
        var result: Result<Data, any Error> = .failure(CocoaError(.fileReadUnknown))
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
            result = Result { try Data(contentsOf: source) }
        }
        if let coordinationError {
            throw coordinationError
        }
        return try result.get()
    }

    /// Copies the file `source` to `destination` as `copy(_:to:progress:)` does, without coordinating: for a copy made
    /// inside a coordinated move, which holds both already (`FolderCopier`).
    static func copyUncoordinated(_ source: URL, to destination: URL, progress: CopyProgress) throws {
        try copyFile(source, to: destination, progress: progress, clones: true)
    }

    /// Copies a file as `FileManager.copyItem` does (`copyfile`, cloning where the volume can), reporting its bytes as
    /// they go and stopping between chunks once `progress` is cancelled.
    private static func copyFile(_ source: URL, to destination: URL, progress: CopyProgress, clones: Bool) throws {
        guard !progress.isCancelled else {
            throw CocoaError(.userCancelled)
        }
        guard let state = copyfile_state_alloc() else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, _, _, context in
            guard let context else {
                return COPYFILE_CONTINUE
            }
            // Continuing past a failed write (a full disk, a volume gone) tries it again, forever: it fails, as
            // `FileManager.copyItem` does, with the write's `errno`.
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_ERR {
                return COPYFILE_QUIT
            }
            let progress = Unmanaged<CopyProgress>.fromOpaque(context).takeUnretainedValue()
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let state {
                var copied: off_t = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                progress.reach(copied)
            }
            return progress.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(progress).toOpaque())
        // `COPYFILE_EXCL`, so a name taken meanwhile is never written over, nor removed below as a partial copy.
        let flags = clones ? COPYFILE_CLONE : COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC
        // Cleared: stopped by the callback, `copyfile` may leave `errno` as it was (its man page; it sets `ECANCELED` here).
        errno = 0
        let result = withExtendedLifetime(progress) {
            copyfile(source.path, destination.path, state, copyfile_flags_t(flags))
        }
        let code = errno
        guard result != 0 else {
            return
        }
        if code != EEXIST {
            try? FileManager.default.removeItem(at: destination)
        }
        if progress.isCancelled {
            throw CocoaError(.userCancelled)
        }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    /// Writes `data` at `url`, atomically. A file there already keeps its creation date, permissions, and extended
    /// attributes, swapped for one holding `data` as an edit saved here is (`MarkdownFileStore.write`): written atomically
    /// alone, a file another Mac edits would be a new one, which a sidebar undo here takes for another item and refuses
    /// (`FileIdentity`). `creating` throws rather than write over one, for a name that was free and may be taken by now.
    static func write(_ data: Data, to url: URL, creating: Bool = false) throws {
        var coordinationError: NSError?
        var writeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do {
                guard !creating || !FileManager.default.fileExists(atPath: target.path) else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try replace(target, with: data)
            } catch {
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError {
            throw error
        }
    }

    /// Makes the item at `url` with `make`, as a coordinated write, so a presenter of a folder above it hears of it: an iOS
    /// build's workspace monitor (`PresenterWorkspaceMonitor`) hears of nothing else.
    static func create(_ url: URL, with make: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var makeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { target in
            do {
                try make(target)
            } catch {
                makeError = error
            }
        }
        if let error = coordinationError ?? makeError {
            throw error
        }
    }

    /// Makes `folder` and the folders missing above it as one `create` of the topmost, whose event relists its parent; an
    /// item already there is left alone. Without `intermediates`, fails as `createDirectory` does.
    static func makeFolder(_ folder: URL, intermediates: Bool = true) throws {
        let fileManager = FileManager.default
        guard intermediates else {
            return try create(folder) { try fileManager.createDirectory(at: $0, withIntermediateDirectories: false) }
        }
        guard !fileManager.fileExists(atPath: folder.path) else {
            return
        }
        var top = folder.standardizedFileURL
        while top.pathComponents.count > 1, !fileManager.fileExists(atPath: top.deletingLastPathComponent().path) {
            top = top.deletingLastPathComponent()
        }
        let below = folder.standardizedFileURL.pathComponents.dropFirst(top.pathComponents.count)
        try create(top) { target in
            try fileManager.createDirectory(at: below.reduce(target) { $0.appendingPathComponent($1) }, withIntermediateDirectories: true)
        }
    }

    /// Writes `data` at `url` through a scratch file `replaceItemAt` swaps in, where a file is there; atomically, as a
    /// new file, otherwise, which replaces a symbolic link there with the file, rather than writing where it leads.
    private static func replace(_ url: URL, with data: Data) throws {
        let fileManager = FileManager.default
        guard (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular else {
            try data.write(to: url, options: .atomic)
            return
        }
        let scratch = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url.deletingLastPathComponent(), create: true
        )
        defer { try? fileManager.removeItem(at: scratch) }
        let replacement = scratch.appendingPathComponent(url.lastPathComponent)
        try data.write(to: replacement)
        _ = try fileManager.replaceItemAt(url, withItemAt: replacement)
    }

    /// Deletes `folder` if nothing is in it but the `.DS_Store` Finder writes in a folder it merely shows, the folder
    /// itself with `rmdir`, so nothing else put there meanwhile goes with it.
    static func removeIfEmpty(_ folder: URL) {
        let contents = { (url: URL) in try? FileManager.default.contentsOfDirectory(atPath: url.path) }
        // Coordinating the deletion tells presenters of what's inside that it went, even when `rmdir` then fails.
        guard let found = contents(folder), found.allSatisfy({ $0 == ".DS_Store" }) else {
            return
        }
        try? delete(folder) { target in
            if contents(target) == [".DS_Store"] {
                try? FileManager.default.removeItem(at: target.appendingPathComponent(".DS_Store"))
            }
            guard rmdir(target.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    /// Deletes `url` with `remove`, after presenters of it, or of anything inside it, have accommodated the deletion.
    static func delete(_ url: URL, with remove: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var removeError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
            do {
                try remove(target)
            } catch {
                removeError = error
            }
        }
        if let error = coordinationError ?? removeError {
            throw error
        }
    }
}
