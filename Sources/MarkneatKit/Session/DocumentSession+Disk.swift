import Foundation

/// What a session does when its file changes, moves, or goes away underneath it.
extension DocumentSession {
    /// Compares the file on disk with the document and waits until the result is applied: a reload, or a conflict when
    /// another app changed it under unsaved edits. A workspace's change monitor can call it for writers that bypass
    /// file coordination; the presenter's own notices request checks without waiting.
    public func checkDisk() async {
        guard let check = requestDiskCheck() else {
            return
        }
        await waitUntilApplied(await check.value)
    }

    /// Withdraws the presenter while the app is in the background: a file coordinator in another app would otherwise wait
    /// on a suspended one.
    public func suspendPresenting() {
        guard phase != .closed, !isPresentingSuspended else {
            return
        }
        isPresentingSuspended = true
        suspendedFile = SuspendedFile(url)
        NSFileCoordinator.removeFilePresenter(presenter)
    }

    /// Sync moved the file at `source`, or the folder it's in, which only a presenter hears of itself.
    func itemMoved(from source: URL, to destination: URL) {
        guard isPresentingSuspended else {
            return
        }
        let (path, from) = ((suspendedFile?.movedTo ?? url).canonicalFilePath, source.canonicalFilePath)
        if path == from {
            suspendedFile?.moved(to: destination)
        } else if path.hasPrefix(from + "/") {
            suspendedFile?.moved(to: destination.appendingPathComponent(String(path.dropFirst(from.count + 1))))
        }
    }

    /// Presents the file again, following it to where it moved meanwhile, and checks it for what changed unheard. Not into
    /// `trashDirectory` where a file is back where sync last had it: put back on another device, a note is written there anew.
    public func resumePresenting(trashDirectory: URL? = nil) {
        guard isPresentingSuspended else {
            return
        }
        isPresentingSuspended = false
        var moved = suspendedFile?.current
        let home = suspendedFile?.movedTo ?? url
        suspendedFile = nil
        guard phase != .closed else {
            return
        }
        if let found = moved {
            let isTrashed = trashDirectory.flatMap { WorkspacePaths.relativePath(of: found, in: $0) } != nil
            // Put by as an earlier version, as a sync app may (`.stversions`), it's not the note even with none in its place.
            if isTrashed && FileManager.default.fileExists(atPath: home.path) || Self.hiddenFolders(of: found) > Self.hiddenFolders(of: home) {
                moved = home
            }
        }
        if let moved, moved.canonicalFilePath != url.canonicalFilePath, FileManager.default.fileExists(atPath: moved.path) {
            presenter.presentedItemDidMove(to: moved)
        }
        NSFileCoordinator.addFilePresenter(presenter)
        requestDiskCheck()
    }

    private static func hiddenFolders(of file: URL) -> Int {
        file.deletingLastPathComponent().pathComponents.count { $0.hasPrefix(".") }
    }

    /// Discards the change on disk and saves the open document over it. Over a file that was deleted meanwhile, it
    /// writes the file back instead.
    public func keepMine() async {
        guard let version = incoming else {
            return
        }
        if isDeleted {
            return await recreate()
        }
        setIncoming(nil)
        await performSave(.overwriting(version.file.stamp))
    }

    /// Discards unsaved edits and reloads the version on disk.
    ///
    /// Nothing needs writing: from the moment the agent found that version, saves stopped (`SessionState`), so the disk
    /// still holds it, or a newer change that arrives as a conflict of its own.
    public func useTheirs() async {
        guard let version = incoming else {
            return
        }
        cancelAutosave()
        let previous = document
        let parsed = await MarkdownParser.parseInBackground(version.file.source).adoptingIdentitiesInBackground(from: previous)
        guard phase == .ready, incoming?.digest == version.digest else {
            return
        }
        setIncoming(nil)
        adopt(parsed, from: version.file, digest: version.digest)
        reloadCount += 1
        onDocumentReplaced?()
        lockIfSaved()
        // The version was read when the conflict was found: whether the file can be written now is the disk's to say.
        requestDiskCheck()
    }

    /// Writes a deleted file back where it was. The session stays deleted until the write is applied, so a check or
    /// save that finds the file missing first can't undo it; a conflict over a file that's gone has nothing left to
    /// keep, and ends.
    public func recreate() async {
        guard isDeleted, phase == .ready else {
            return
        }
        setIncoming(nil)
        await performSave(.recreating)
    }

    /// Has a deleted file go back to `new`, its workspace's folder having moved: a deletion once announced, the presenter
    /// follows nothing, and the old folder would be made again.
    public func restore(to new: URL) {
        guard isDeleted, phase != .closed else {
            return
        }
        if !isPresentingSuspended {
            NSFileCoordinator.removeFilePresenter(presenter)
        }
        state.update { $0.url = new }
        url = new
        if !isPresentingSuspended {
            NSFileCoordinator.addFilePresenter(presenter)
        }
    }

    /// Applies one event from the stream, in order. Requests disk checks rather than waiting on them: a check's result
    /// arrives on this same stream, behind the event being applied.
    func handle(_ event: SessionEvent) async {
        switch event {
        case .moved(let new):
            // A case-only rename passes through a hidden name; the move after it lands on the real one.
            guard !new.pathComponents.contains(where: { $0.hasPrefix(CoordinatedFiles.temporaryPrefix) }) else {
                return
            }
            url = new
            if isDeleted {
                // An earlier look at the old path found nothing; this looks at where the file went.
                requestDiskCheck()
            }
        case .changed:
            requestDiskCheck()
        case .gainedVersion:
            keepOtherVersions()
        case .deleted:
            markDeleted()
            // The check's coordinated read waits for the deleter to finish; a delete that failed leaves the file there,
            // and the check presents it again.
            requestDiskCheck()
        case .found(let finding):
            switch finding.result {
            case .checked(let check):
                await receive(check, duringSave: false)
                // One gained before the file changed may have been the note's own text until now.
                keepOtherVersions()
            case .saved(let outcome):
                await apply(outcome)
            }
            presentAgainIfReplaced()
            lockIfSaved()
            finishedApplying(finding.sequence)
        }
    }

    /// Asks the agent for a check whose result arrives as an event, and returns it (its value is the finding's
    /// sequence). A request made while an earlier one waits for the agent to start it joins that one, which reads the
    /// disk after both were made.
    @discardableResult
    func requestDiskCheck() -> Task<Int, Never>? {
        guard phase == .ready || phase == .locked else {
            return nil
        }
        let joinsQueued = state.update { values in
            defer { values.checkQueued = true }
            return values.checkQueued
        }
        if joinsQueued, let queuedCheck {
            return queuedCheck
        }
        let check = Task { [agent, presenter] in await agent.checkDisk(presenter: presenter) }
        queuedCheck = check
        return check
    }

    /// Registers the presenter again for a file that replaced the one it was registered for
    /// (`SessionState.Values.presentsReplacedFile`), so renames and deletions of this one reach it.
    private func presentAgainIfReplaced() {
        let replaced = state.update { values in
            defer { values.presentsReplacedFile = false }
            return values.presentsReplacedFile
        }
        guard replaced, phase == .ready || phase == .locked, !isPresentingSuspended else {
            return
        }
        NSFileCoordinator.removeFilePresenter(presenter)
        NSFileCoordinator.addFilePresenter(presenter)
    }

    private func apply(_ outcome: SaveOutcome) async {
        switch outcome {
        case .upToDate, .skipped:
            break
        case .saved(let serialized, let generation, let mode, let key):
            setKey(key)
            applySaved(serialized, generation: generation)
            if mode == .recreating {
                restoreIfDeleted()
            }
        case .failed(DocumentFileAgent.lockedMessage, _):
            fileWasLocked()
        case .failed(let message, _):
            saveFailure = message
        case .changedOnDisk(let check):
            await receive(check, duringSave: true)
        }
    }

    /// Acts on what a look at the disk found: reloads a change when nothing is unsaved, and otherwise holds it as a
    /// conflict. A save only looks when it has unsaved edits, so a change it found is always a conflict.
    private func receive(_ check: DiskCheck, duringSave: Bool) async {
        guard phase == .ready || phase == .locked else {
            return
        }
        switch check {
        case .missing(let checked):
            if checked != state.snapshot.url {
                requestDiskCheck()
            } else if !isDeleted {
                markDeleted()
            }
        case .unreadable(let error) where phase == .locked && error is NoteLockError:
            fail(.unreadable(error.localizedDescription))
        case .unreadable:
            // Usually mid-write by another app; its next change notification checks again.
            break
        case .locked:
            restoreIfDeleted()
            fileWasLocked()
        case .unchanged where phase == .locked:
            // Compared with a document let go of since: the next look brings the text.
            requestDiskCheck()
        case .unchanged(let reason, let key):
            fileIsUnchanged(reason, key: key)
        case .changed(let version) where phase == .ready && version.digest == version.replacing:
            // A second look taken while the first one's text was still opening.
            fileIsUnchanged(version.file.readOnlyReason, key: version.file.form.key)
        case .changed(let version):
            restoreIfDeleted()
            setKey(version.file.form.key)
            if saveFailure == DocumentFileAgent.lockedMessage {
                saveFailure = nil
            }
            if phase == .locked {
                await show(version.file, digest: version.digest)
            } else if duringSave {
                await holdOrMerge(version)
            } else {
                await reload(version)
            }
        }
    }

    private func fileIsUnchanged(_ reason: ReadOnlyReason?, key: NoteKey?) {
        restoreIfDeleted()
        setKey(key)
        turnReadOnly(reason)
        if saveFailure == DocumentFileAgent.lockedMessage {
            // Unlocked, so the edits it held up can be saved.
            saveFailure = nil
            scheduleAutosave()
        }
    }

    private func reload(_ version: DiskVersion) async {
        guard !hasUnsavedChanges else {
            await holdOrMerge(version)
            return
        }
        let previous = document
        let parsed = await MarkdownParser.parseInBackground(version.file.source).adoptingIdentitiesInBackground(from: previous)
        guard phase == .ready else {
            return
        }
        // An edit made while parsing turns the reload into a conflict instead of discarding it. Saves stay stopped
        // meanwhile, so that edit can't have overwritten the change.
        guard !hasUnsavedChanges else {
            await holdOrMerge(version)
            return
        }
        setIncoming(nil)
        adopt(parsed, from: version.file, digest: version.digest)
        reloadCount += 1
        onDocumentReplaced?()
    }

    /// Merges `version` into unsaved edits when it's a rewrite of the file Markneat made (`mergeRewrite`), and
    /// otherwise holds it as a conflict.
    private func holdOrMerge(_ version: DiskVersion) async {
        if await mergeRewrite(version) {
            return
        }
        hold(version)
    }

    /// Takes `version`, a rewrite of the file Markneat made (`RewriteExpectations`), together with the unsaved edits
    /// made since the text it rewrote: the two merged by lines (`LineMerge`), the edits still unsaved over the version on
    /// disk. Only over the very text the document was built from (`replacing`), with no conflict held: another writer's
    /// change in between would be reverted. `false`, leaving a conflict, when it's no such rewrite, the two touch the same
    /// lines, an editor holds keystrokes it hasn't committed (which the merged document would drop), or an edit lands
    /// while it merges.
    private func mergeRewrite(_ version: DiskVersion) async -> Bool {
        guard let rewrites, let replacing = version.replacing, let base = rewrites.base(of: version.digest, over: replacing),
              incoming == nil, !hasUncommittedEdits, version.file.readOnlyReason == nil, let current = document else {
            return false
        }
        let merging = contentGeneration
        guard let parsed = await Self.merged(base: base, ours: current, theirs: version.file.source.bytes),
              phase == .ready, contentGeneration == merging, !hasUncommittedEdits, incoming == nil else {
            return false
        }
        rewrites.take(version.digest, over: replacing)
        setIncoming(nil)
        state.update { $0.clearUnreviewed(version.digest) }
        setDocument(parsed)
        turnReadOnly(nil)
        hasUnsavedEdits = true
        scheduleAutosave()
        reloadCount += 1
        onDocumentReplaced?()
        return true
    }

    /// `ours`, written, and `theirs` merged by lines over `base`, and parsed with `ours`' identities kept; off the main
    /// actor, as a large note's merge takes a while. `nil` when they touch the same lines, or they aren't text.
    @concurrent
    private static func merged(base: [UInt8], ours: MarkdownDocument, theirs: [UInt8]) async -> MarkdownDocument? {
        guard let baseText = String(bytes: base, encoding: .utf8), let theirsText = String(bytes: theirs, encoding: .utf8),
              let oursText = String(bytes: MarkdownSerializer.serialize(ours).bytes, encoding: .utf8),
              let merged = LineMerge.merge(base: baseText, ours: oursText, theirs: theirsText) else {
            return nil
        }
        return await MarkdownParser.parseInBackground(SourceBuffer(bytes: Array(merged.utf8))).adoptingIdentitiesInBackground(from: ours)
    }

    /// Holds `version` as a conflict, writable or not as it is: Keep Mine writes over it where it can be written.
    private func hold(_ version: DiskVersion) {
        cancelAutosave()
        setIncoming(version)
        // The conflict is why nothing saves now.
        saveFailure = nil
        turnReadOnly(version.file.readOnlyReason)
    }

    /// A file that comes back (a `git checkout` restoring it, or another app's replacing save, which announces itself
    /// as a deletion first) is presented again, and its pending edits autosave as before.
    private func restoreIfDeleted() {
        guard isDeleted else {
            return
        }
        isDeleted = false
        state.update { values in
            values.isDeleted = false
            values.deletionAnnounced = false
        }
        if hasUnsavedChanges, incoming == nil {
            scheduleAutosave()
        } else if !hasUnsavedChanges {
            // One of a try to put it back.
            saveFailure = nil
        }
    }

    /// Stops saving until the file comes back or `recreate()` writes it where it was. A file that's gone has no
    /// permissions left to keep it from being written back; one shown as a lossy decoding stays read-only, since writing
    /// back what it shows would write that damage.
    private func markDeleted() {
        cancelAutosave()
        // A lock on it is gone too: trying again would write what it held back as plain text.
        saveFailure = nil
        isDeleted = true
        state.update { $0.isDeleted = true }
        url = state.snapshot.url
        if (heldReadOnlyReason ?? readOnlyReason) == .notWritable {
            turnReadOnly(nil)
        }
    }
}
