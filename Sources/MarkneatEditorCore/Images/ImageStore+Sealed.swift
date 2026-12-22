import MarkneatKit
import Synchronization

/// Letting go of locked images.
nonisolated extension ImageStore {
    /// Forgets the locked images, as the notes' keys come or go: with one they load, without, they show as missing. Those
    /// showing stay while any key is left, as a relock takes them all.
    @MainActor
    package func forgetSealed() {
        keyChanges.add(1, ordering: .sequentiallyConsistent)
        let isRelocked = keys?.isEmpty ?? true
        let sealed = entries.withLock { entries in
            let sealed = entries.filter { $0.value.isSealed && (isRelocked || !$0.value.hasLoaded || $0.value.failed) }.map(\.key)
            sealed.forEach { entries[$0] = nil }
            return sealed
        }
        for key in sealed {
            images.remove(key)
            NotificationCenter.default.post(name: Self.didLoad, object: self, userInfo: [Self.keyInfo: key])
        }
        if isRelocked {
            forgetJustSealed()
        }
    }

    /// Forgets the images whose files were sealed after they loaded, as locking the note that shows them does. Its reads
    /// are off the main actor, on files that needn't download.
    private func forgetJustSealed() {
        let loaded = entries.withLock { $0.filter { $0.value.hasLoaded && !$0.value.isSealed }.map(\.key) }
        let files = loaded.compactMap { key in URL(string: key).flatMap { $0.isFileURL ? (key, $0) : nil } }
        guard !files.isEmpty else {
            return
        }
        Self.checks.async { [self] in
            for (key, url) in files {
                guard let file = ImageReads.readableImageFile(url, local: true), LockedImageEnvelope.isLocked(file.url) else {
                    continue
                }
                forget(key)
                Task { @MainActor in
                    NotificationCenter.default.post(name: Self.didLoad, object: self, userInfo: [Self.keyInfo: key])
                }
            }
        }
    }
}
