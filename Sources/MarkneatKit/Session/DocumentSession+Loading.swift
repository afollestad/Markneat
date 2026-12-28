import Foundation

/// How a session's file becomes its document, and a locked note's stays shut until its key is unlocked.
extension DocumentSession {
    func load() async {
        guard phase == .loading else {
            return
        }
        if !isPresentingSuspended {
            NSFileCoordinator.addFilePresenter(presenter)
        }
        let file: LoadedMarkdownFile
        do {
            file = try await agent.load(presenter: presenter)
        } catch MarkdownFileError.binary {
            fail(.binary)
            return
        } catch MarkdownFileError.locked {
            guard phase == .loading else {
                return
            }
            isProtected = true
            phase = .locked
            followEvents()
            return
        } catch {
            fail(.unreadable(error.localizedDescription))
            return
        }
        guard phase == .loading else {
            return
        }
        setKey(file.form.key)
        await show(file, digest: nil)
        guard phase == .ready || phase == .locked else {
            return
        }
        // Started only now, so notices that arrived while loading wait in the stream until there's a document.
        followEvents()
    }

    private func followEvents() {
        eventTask = Task { [weak self, events] in
            for await event in events {
                await self?.handle(event)
            }
        }
        keepOtherVersions()
    }

    /// Parses `file` and opens it, a large one's start first; `digest` as `adopt(_:from:digest:)` takes it.
    func show(_ file: LoadedMarkdownFile, digest: Data?) async {
        phase = .loading
        let parsed: MarkdownDocument?
        if let start = await parsePreview(file.source) {
            guard phase == .loading else {
                return
            }
            preview = isRelocked(file.form.key) ? nil : start
            parsed = await parseRest(file.source, start)
        } else {
            parsed = await MarkdownParser.parseInBackground(file.source)
        }
        guard let parsed, phase == .loading else {
            return
        }
        preview = nil
        guard !isRelocked(file.form.key) else {
            letGo()
            return
        }
        isGated = false
        adopt(parsed, from: file, digest: digest)
        phase = .ready
    }

    /// Whether `key` opened a file before the keys were let go of, and what it opened mustn't show now.
    func isRelocked(_ key: NoteKey?) -> Bool {
        guard let key, let keys = rewrites?.keys else {
            return false
        }
        return keys.isClosing || keys.key(for: key.parameters) != key
    }

    func fail(_ failure: DocumentLoadFailure) {
        guard phase == .loading || phase == .locked else {
            return
        }
        phase = .failed(failure)
    }

    /// `key` is what the note's file is sealed with, `nil` for a plain one.
    func setKey(_ key: NoteKey?) {
        self.key = key
        setProtected(key != nil)
        let isRelocked = isRelocked(key)
        if isGated != isRelocked {
            isGated = isRelocked
        }
    }

    private func setProtected(_ isProtected: Bool) {
        if self.isProtected != isProtected {
            self.isProtected = isProtected
        }
    }

    /// The open note's file was locked with a key that isn't unlocked here, as by another device: lets the document go,
    /// unless it holds edits, which would go with it.
    func fileWasLocked() {
        guard phase == .ready else {
            return
        }
        setProtected(true)
        guard !hasUnsavedChanges else {
            saveFailure = DocumentFileAgent.lockedMessage
            return
        }
        lockedInSight = true
        letGo()
    }

    /// The notes' keys were let go of: lets go of a locked note's document too, or, while it holds edits that aren't
    /// saved, only gates it, its key kept to save them.
    func relock() {
        gate()
        lockIfSaved()
    }

    func gate() {
        guard isProtected, phase == .ready || phase == .loading else {
            return
        }
        // A loading one is let go of once it's parsed (`show(_:digest:)`).
        isGated = true
        preview = nil
    }

    /// Finishes `relock()` once what it waited for is saved. A deleted note's text is all that's left to restore it from.
    func lockIfSaved() {
        // While the keys are only closing, its key is still to seal the images brought into it.
        guard isGated, rewrites?.keys?.isClosing != true, phase == .ready, !hasUnsavedChanges, !isDeleted else {
            return
        }
        letGo()
    }

    /// Opens the gate once the key kept behind it is unlocked again, which a file that's gone couldn't tell. A note with
    /// no key, locked elsewhere over edits here, waits for its file to open.
    func openGate() {
        if isGated, phase == .ready, let key {
            setKey(key)
        }
    }

    private func letGo() {
        cancelAutosave()
        phase = .locked
        isGated = false
        key = nil
        dropDocument()
        // The text shown once it opens again is a reload to views that kept the old one's.
        reloadCount += 1
    }

    /// Makes `parsed` the document, as read from `file`, with nothing unsaved. `digest` names the change on disk this
    /// reviews; a newer one the agent has found since keeps saves stopped until it's applied too. A reload passes the
    /// parse with the identities of blocks that didn't change already adopted (`adoptingIdentitiesInBackground(from:)`),
    /// so the editor keeps its place and caret.
    func adopt(_ parsed: MarkdownDocument, from file: LoadedMarkdownFile, digest: Data?) {
        readOnlyReason = file.readOnlyReason
        heldReadOnlyReason = nil
        // The document is the file's now: nothing unsaved is left to fail.
        saveFailure = nil
        state.update { values in
            values.encoding = file.form.encoding
            // Let go of while this was parsed; what the agent read since is newer.
            values.key = values.key ?? file.form.key
            values.isReadOnly = file.readOnlyReason != nil
            if let digest {
                values.clearUnreviewed(digest)
            }
        }
        setDocument(parsed, saved: true)
        hasUnsavedEdits = false
    }
}
