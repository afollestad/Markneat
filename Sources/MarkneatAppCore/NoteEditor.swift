import Foundation
import MarkneatKit
import Observation

/// The note the watch shows: its session's document read as blocks (`NoteReading`), again each time it changes, a large
/// file's start first.
@MainActor
@Observable
package final class NoteEditor {
    /// Where it is in the workspace, which follows the file as it moves.
    package internal(set) var path: String
    package private(set) var reading: NoteReading?
    package private(set) var headings: [OutlineHeading] = []
    package private(set) var failure: DocumentLoadFailure?
    /// The note is locked, and its key isn't unlocked.
    package private(set) var isLocked = false
    /// The session's, mirrored as `isEditable` is: the note's file is locked, open here or not.
    package private(set) var isProtected = false
    package private(set) var allowsRemoteImages: Bool
    /// Whether an image it shows comes from the web.
    package private(set) var hasRemoteImages = false
    /// Whether the session takes edits, with no conflict held, mirrored here for screens, as the session changes under
    /// them.
    package private(set) var isEditable = false
    /// The session's, mirrored as `isEditable` is.
    package private(set) var shareLock: ShareLock?
    /// The session's, mirrored as `isEditable` is: a change elsewhere it holds over unsaved edits, until one is kept.
    package private(set) var hasConflict = false
    /// Trashed, or moved out of the workspace, from here or elsewhere: it isn't opened again.
    package internal(set) var isGone = false
    /// The screens showing it, as one note shows on two (`WorkspaceBrowser.open(_:)`).
    @ObservationIgnored var holders = 1
    @ObservationIgnored private(set) var session: DocumentSession
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var locking: Task<Void, Never>?
    @ObservationIgnored private var forgetting: Task<Void, Never>?
    /// The `contentGeneration` `reading` shows, whose blocks an edit names; `nil` for a large file's preview.
    @ObservationIgnored private(set) var readGeneration: Int?

    /// What opens the locked images it shows.
    @ObservationIgnored let keys: NoteKeyring?
    @ObservationIgnored private let notes: NotesLockService?

    init(path: String, session: DocumentSession, allowsRemoteImages: Bool, keys: NoteKeyring?, notes: NotesLockService? = nil) {
        self.path = path
        self.session = session
        self.keys = keys
        self.notes = notes
        self.allowsRemoteImages = allowsRemoteImages
    }

    /// The folder its images and links resolve in.
    package var folder: URL {
        session.url.deletingLastPathComponent()
    }

    package var url: URL {
        session.url
    }

    /// Counts the notes' keys coming and going, after which a locked image that couldn't be read may be.
    package var keyChanges: Int {
        notes?.keyChanges ?? 0
    }

    /// Deleted by another app or device, as sync does; the file may come back.
    package var isDeleted: Bool {
        session.isDeleted
    }

    /// The person scrolled it or typed in it, which puts off the notes' relock.
    package func used() {
        notes?.noteActivity()
    }

    func remoteImagesAllowed() {
        allowsRemoteImages = true
    }

    /// Follows `session` in place of the one let go, showing what it read until the new one reads; another screen of
    /// the note may have allowed its web images meanwhile.
    func attach(_ session: DocumentSession, allowsRemoteImages: Bool) {
        stop()
        self.session = session
        self.allowsRemoteImages = self.allowsRemoteImages || allowsRemoteImages
        // Its generations count from the start again: until it reads, the blocks shown are the old session's.
        readGeneration = nil
        isEditable = false
        holders = 1
    }

    /// Reads the document each time it changes, calling `onMove` as its file moves and locking it as `shareLock` says,
    /// until `stop()`.
    func start(onMove: @escaping (URL) -> Void, shareLock: @escaping @MainActor @Sendable () -> ShareLock?) {
        guard following == nil else {
            return
        }
        forgetting?.cancel()
        forgetting = nil
        following = Task { [weak self, session] in
            let changes = Observations { [session] in
                // An edit changes `document`, which nothing else read here follows.
                _ = session.document
                return (
                    session.phase, session.contentGeneration, session.reloadCount, session.preview != nil, session.url,
                    session.isEditable, session.shareLock, session.hasConflict, session.isShut, session.isProtected
                )
            }
            var lastURL = session.url
            // The content shown, so a move alone reads nothing again.
            var shown: (generation: Int, reloads: Int)?
            for await (phase, generation, reloads, _, url, isEditable, lock, hasConflict, isShut, isProtected) in changes {
                guard let self else {
                    return
                }
                if url != lastURL {
                    lastURL = url
                    onMove(url)
                }
                mirror(isEditable: isEditable && !hasConflict, shareLock: lock, hasConflict: hasConflict)
                mirror(isShut: isShut, isProtected: isProtected)
                guard !isShut else {
                    letGoOfReading()
                    shown = nil
                    continue
                }
                switch phase {
                case .failed(let failure):
                    self.failure = failure
                case .ready:
                    self.failure = nil
                    guard let document = session.document, shown.map({ $0 != (generation, reloads) }) ?? true else {
                        continue
                    }
                    shown = (generation, reloads)
                    await show(document, generation: generation)
                case .loading:
                    if reading == nil, let preview = session.preview {
                        await show(preview.document, generation: nil)
                    }
                case .locked, .closed:
                    break
                }
            }
        }
        followLock(shareLock)
    }

    func stop() {
        following?.cancel()
        following = nil
        locking?.cancel()
        locking = nil
        forgetAtRelock()
    }

    /// A screen under another's keeps a stopped note's reading, which no session's relock clears.
    private func forgetAtRelock() {
        guard forgetting == nil, session.isProtected, let notes, let keys else {
            return
        }
        forgetting = Task { [weak self] in
            for await _ in Observations({ notes.keyChanges }) {
                guard let self else {
                    return
                }
                if keys.isEmpty {
                    letGoOfReading()
                }
            }
        }
    }

    private func followLock(_ shareLock: @escaping @MainActor @Sendable () -> ShareLock?) {
        locking = Task { [weak self, session] in
            for await lock in Observations({ shareLock() }) {
                guard self != nil else {
                    return
                }
                session.lock(lock)
            }
        }
    }

    private func mirror(isEditable: Bool, shareLock: ShareLock?, hasConflict: Bool) {
        if (self.isEditable, self.shareLock, self.hasConflict) != (isEditable, shareLock, hasConflict) {
            (self.isEditable, self.shareLock, self.hasConflict) = (isEditable, shareLock, hasConflict)
        }
    }

    private func mirror(isShut: Bool, isProtected: Bool) {
        if isLocked != isShut {
            isLocked = isShut
        }
        if self.isProtected != isProtected {
            self.isProtected = isProtected
        }
    }

    private func letGoOfReading() {
        (reading, headings, hasRemoteImages) = (nil, [], false)
        readGeneration = nil
    }

    private func show(_ document: MarkdownDocument, generation: Int?) async {
        let read = await Self.read(document, in: folder)
        guard !Task.isCancelled else {
            return
        }
        (reading, headings, hasRemoteImages) = (read.reading, read.headings, read.hasRemoteImages)
        readGeneration = generation
    }

    @concurrent
    private static func read(_ document: MarkdownDocument, in folder: URL) async -> ReadNote {
        let reading = NoteReading(document)
        let headings = Array(DocumentOutline.headings(of: document).prefix(outlineLimit))
        return ReadNote(reading: reading, headings: headings, hasRemoteImages: hasRemoteImages(reading, in: folder))
    }

    /// The outline's rows, which a bare `List` shows (`Sources/MarkneatUI/Views/AGENTS.md`).
    nonisolated static let outlineLimit = 300
}

private struct ReadNote {
    let reading: NoteReading
    let headings: [OutlineHeading]
    let hasRemoteImages: Bool
}
