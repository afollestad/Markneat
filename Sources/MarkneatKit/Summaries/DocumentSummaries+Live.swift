import Foundation

/// The open note's task count, which its editor reports as boxes are checked, ahead of its file and the quiet period.
extension DocumentSummaries {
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
        blankEntry(at: path, isLocked: true)
        // After any read under way, which may have begun before the lock.
        request(path)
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
