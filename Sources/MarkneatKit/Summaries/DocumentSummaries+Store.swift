import Foundation

/// Keeping the model's lines across launches (`SummaryStore`).
extension DocumentSummaries {
    /// How long a change waits for others to write with it.
    static let saveDelay = Duration.seconds(5)

    /// Writes everything kept now, returning once it and any write before it are on disk.
    public func flush() async {
        saveTask?.cancel()
        saveTask = nil
        await withCheckedContinuation { continuation in
            if needsSave {
                save { continuation.resume() }
            } else {
                saving.async { continuation.resume() }
            }
        }
    }

    /// Moves what the last launch kept for `path` into `entries`, where its row and its checks find it.
    func adopt(_ path: String) {
        guard !kept.isEmpty, entries[path] == nil, let kept = kept.removeValue(forKey: SummaryStore.key(of: path)) else {
            return
        }
        entries[path] = Entry(kept)
    }

    /// Drops what's kept for the file at `path`, and for the path it had before another app renamed it or its folder moved,
    /// told by its text: another file with the same text only has its line made again.
    func forgetLine(at path: String) {
        var isForgotten = entries[path]?.kept != nil
        if let digest = entries[path]?.digest {
            let earlier = entries.filter { $0.key != path && $0.value.digest == digest && watchers[$0.key] == nil }.keys
            earlier.forEach { entries[$0] = nil }
            let stored = kept.filter { $0.value.digest == digest }.keys
            stored.forEach { kept[$0] = nil }
            isForgotten = isForgotten || !earlier.isEmpty || !stored.isEmpty
        }
        if isForgotten {
            keptChanged()
        }
    }

    /// Something kept changed: writes it soon. Use counts alone wait for the next change, or quit.
    func keptChanged() {
        needsSave = true
        guard store != nil, saveTask == nil else {
            return
        }
        saveTask = Task { [clock] in
            guard (try? await clock.sleep(for: Self.saveDelay)) != nil, !Task.isCancelled else {
                return
            }
            saveTask = nil
            save()
        }
    }

    private func save(then done: (@Sendable () -> Void)? = nil) {
        needsSave = false
        guard let store else {
            done?()
            return
        }
        let entries = entries
        let kept = kept
        saving.async {
            var all = kept
            // Hashed here: a launch's thousands of paths would hold the main thread.
            for (path, entry) in entries {
                all[SummaryStore.key(of: path)] = entry.kept
            }
            store.save(all)
            done?()
        }
    }
}

extension DocumentSummaries.Entry {
    init(_ kept: SummaryStore.Kept) {
        // Without a count, read again: its digest is unchanged, so the model's line stays without a run.
        self.init(stamp: kept.tasks == nil ? nil : kept.stamp, digest: kept.digest, tasks: kept.tasks ?? .none, lastUsed: kept.lastUsed)
        if kept.isDeclined {
            model = .declined
            excerpt = kept.line
        } else {
            model = .done
            summary = kept.line
        }
    }

    /// What the next launch keeps.
    var kept: SummaryStore.Kept? {
        guard trashes == 0, !isGone else {
            return nil
        }
        return switch model {
        case .done:
            SummaryStore.Kept(stamp: stamp, digest: digest, line: summary, isDeclined: false, tasks: tasks, lastUsed: lastUsed)
        case .declined:
            SummaryStore.Kept(stamp: stamp, digest: digest, line: excerpt, isDeclined: true, tasks: tasks, lastUsed: lastUsed)
        case .pending where modelLine != nil:
            // The line for the text before, without that text's digest: read again, and on show until its run ends.
            SummaryStore.Kept(stamp: nil, digest: nil, line: summary, isDeclined: false, tasks: tasks, lastUsed: lastUsed)
        case .none, .pending, .provisional:
            nil
        }
    }

    /// The model's line on show, for this text or the one before; else a pending entry shows an excerpt or a placeholder.
    var modelLine: String? {
        model == .done || model == .pending && summary != excerpt ? summary : nil
    }
}
