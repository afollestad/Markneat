import Foundation

/// The open note's task count, which its editor reports as boxes are checked, ahead of its file and the quiet period.
extension DocumentSummaries {
    /// By real path.
    public enum NoteChange {
        case locked(String)
        /// A folder's too.
        case moved(from: String, destination: String)
    }

    /// The editor holding the file at real path `path` counts `tasks`; `nil` once it lets go of the file, saved.
    public func setLiveTasks(_ tasks: TaskProgress?, for path: String) {
        guard let tasks else {
            guard liveTasks.removeValue(forKey: path) != nil else {
                return
            }
            // Reads went on under the editor's count; the check catches the last save, so the row keeps the editor's
            // count until it lands rather than showing an older read's.
            if watchers[path] != nil {
                request(path)
            }
            return
        }
        liveTasks[path] = tasks
        // Not `showEntry`: before the row's first read, it would take the line held for the summary away.
        if let summary = live[path]?.summary, summary.tasks != tasks {
            summary.tasks = tasks
        }
    }

    /// The note at real path `path` was locked: its row says nothing of its text from now, open or not.
    public func noteLocked(at path: String) {
        liveTasks[path] = nil
        onNoteChange?(.locked(path))
        blankEntry(at: path, isLocked: true)
        // After any read under way, which may have begun before the lock.
        request(path)
    }

    /// The same for a note another device locked. What the last launch kept goes with it, but for what's been shown since: it
    /// may be of this note where it was before, and the model makes the others' lines again.
    public func noteLockedElsewhere(at path: String) {
        kept = [:]
        // Even with none: the file may hold some this version doesn't take.
        keptChanged()
        noteLocked(at: path)
    }

    /// The same for each of the notes at real paths `paths`, found locked, that anything is still kept or being read of.
    public func notesFoundLocked(at paths: [String]) {
        if !paths.isEmpty {
            dropGoneLines()
        }
        for path in paths {
            adopt(path)
            if entries[path]?.isLocked == false {
                noteLocked(at: path)
                continue
            }
            onNoteChange?(.locked(path))
            if reading == path {
                request(path)
            }
        }
    }

    /// Markneat moved or renamed the item at real path `from` to `destination`, its files' summaries with it: the rows
    /// there show them at once, and a check confirms them.
    public func itemMoved(from: String, to destination: String) {
        onNoteChange?(.moved(from: from, destination: destination))
        adopt(from)
        moveLiveTasks(from: from, to: destination)
        let prefix = from + "/"
        let renamed = (from as NSString).lastPathComponent != (destination as NSString).lastPathComponent
        for (path, entry) in entries where path == from || path.hasPrefix(prefix) {
            keptChanged()
            entries[path] = nil
            // A summary leaves out a line that repeats the file's name, so a renamed file's is read again.
            var carried = entry
            if path == from && renamed {
                carried.stamp = nil
            }
            let landed = destination + path.dropFirst(from.count)
            adopt(landed)
            entries[landed] = carried
            if carried.isGone {
                // A monitor can hear of the move before this, and miss the file at its old path; or it's not in the folder.
                request(landed)
            }
        }
    }

    /// Carries what's kept of the file at real path `from`, if the app hasn't yet, to `destination`, where sync has it now,
    /// in place of what was kept of a file gone from there.
    public func fileMoved(from: String, to destination: String) {
        onNoteChange?(.moved(from: from, destination: destination))
        adopt(from)
        adopt(destination)
        let isLeft = isLeft(from, for: destination)
        if !isLeft {
            requests.removeAll { $0 == from }
        }
        if reading == from {
            // It may hold what the file said before a lock that came with the move.
            dropsReading = true
            if isLeft {
                request(from)
            }
        }
        guard var entry = entries.removeValue(forKey: from) else {
            return
        }
        // Read again: a line that repeats the file's name is left out.
        entry.stamp = nil
        entries[destination] = entry
        keptChanged()
        if live[from] != nil {
            // Another file may be there by now.
            showEntry(at: from)
            if isLeft {
                request(from)
            }
        }
        if live[destination] != nil {
            request(destination)
        }
    }

    /// Carries what's kept of a workspace's files as its folder moved from real path `from` to `destination`.
    public func workspaceMoved(from: String, to destination: String) {
        if !isLeft(from, for: destination) {
            requests.removeAll { $0.hasPrefix(from + "/") }
        }
        if let reading, reading.hasPrefix(from + "/") {
            // It would land where the file was, maybe with what a note locked there since said.
            dropsReading = true
            let moved = destination + reading.dropFirst(from.count)
            if isLeft(reading, for: moved) {
                request(reading)
            }
            request(moved)
        }
        itemMoved(from: from, to: destination)
    }

    /// Whether the file moved from `path` to `destination` can't be read at `path` now: renamed only in case, it can, and what
    /// it says would be kept under a name no lock of it clears.
    private func isLeft(_ path: String, for destination: String) -> Bool {
        !FileNames.isSameItem(URL(fileURLWithPath: path), URL(fileURLWithPath: destination))
    }

    /// The lock of the note at real path `path` was removed: its row reads it now rather than once it's quiet.
    public func lockRemoved(at path: String) {
        request(path)
    }

    /// Carries the editors' counts under real path `from` to `destination`, as the item there moved.
    public func moveLiveTasks(from: String, to destination: String) {
        let prefix = from + "/"
        for (path, tasks) in liveTasks where path == from || path.hasPrefix(prefix) {
            liveTasks[path] = nil
            liveTasks[destination + path.dropFirst(from.count)] = tasks
        }
    }

    func shownTasks(at path: String) -> TaskProgress {
        liveTasks[path] ?? entries[path]?.tasks ?? .none
    }
}
