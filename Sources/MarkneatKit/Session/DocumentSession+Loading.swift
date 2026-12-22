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
        guard phase == .ready else {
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
    }

    /// Parses `file` and opens it, a large one's start first; `digest` as `adopt(_:from:digest:)` takes it.
    func show(_ file: LoadedMarkdownFile, digest: Data?) async {
        phase = .loading
        let parsed: MarkdownDocument?
        if let start = await parsePreview(file.source) {
            guard phase == .loading else {
                return
            }
            preview = start
            parsed = await parseRest(file.source, start)
        } else {
            parsed = await MarkdownParser.parseInBackground(file.source)
        }
        guard let parsed, phase == .loading else {
            return
        }
        adopt(parsed, from: file, digest: digest)
        preview = nil
        phase = .ready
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
        cancelAutosave()
        phase = .locked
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
            values.isReadOnly = file.readOnlyReason != nil
            if let digest {
                values.clearUnreviewed(digest)
            }
        }
        setDocument(parsed, saved: true)
        hasUnsavedEdits = false
    }
}
