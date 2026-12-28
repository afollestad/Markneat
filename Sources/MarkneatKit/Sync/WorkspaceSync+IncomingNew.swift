import Foundation

/// A file another Mac, or someone else, sends that nothing here holds.
extension WorkspaceSync {
    /// Nothing here holds the record's file: it's new, or was deleted here, which an edit from another Mac wins over. An
    /// item already at its path is the same file when it holds the same content; one never synced becomes this record's
    /// version here (`takeUnsynced`), unless it's claimed (`placeBesideClaim`); and of two synced records claiming one path,
    /// the one that `yields` moves to a free name. `false` when a write or move it needed failed, or it waits
    /// (`placeBesideClaim`).
    func placeNew(_ place: inout FilePlacement) -> Bool {
        let files = place.files
        let store = files.store
        let path = place.target
        let url = files.root.appendingPathComponent(path)
        guard let occupant = WorkspaceScanner.item(at: url, path: path) else {
            // A link the person made, which sync lists nothing of, keeps its name.
            return files.write(place.incoming, at: FileNames.exists(url) ? files.freePath(beside: path) : path, id: place.id)
        }
        let held = files.onDisk(path).lowercased()
        let occupantID = store.entries(in: place.id.zone).first { $0.key != place.id && $0.value.path.lowercased() == held }?.key
        guard !occupant.isFolder else {
            return files.write(place.incoming, at: files.freePath(beside: path), id: place.id)
        }
        if occupantID == nil, let placed = placeBesideClaim(place) {
            return placed
        }
        guard let occupantID, let agreed = store.occupying(occupantID) else {
            return takeUnsynced(&place, entered: occupantID)
        }
        guard Self.yields(occupantID, agreed, to: place.id, place.agreed, claims: store.claims) else {
            return files.write(place.incoming, at: files.freePath(beside: path), id: place.id)
        }
        guard let moved = files.move(path, to: files.freePath(beside: path)) else {
            return false
        }
        files.setEntry(occupantID, path: moved)
        queueIfDiffering(occupantID)
        store.noteTookPlace(place.id, at: path)
        return files.write(place.incoming, at: path, id: place.id)
    }

    /// Takes this Mac's own file at `place`'s path, never synced, for the record's version here, or keeps them apart: the
    /// record goes beside it (`staysApart`), or keeps its name, the file moved aside.
    /// `entered` is the record the file was to be saved as.
    private func takeUnsynced(_ place: inout FilePlacement, entered: SyncRecordID?) -> Bool {
        let (files, path) = (place.files, place.target)
        guard let digest = SyncDigest.ofFile(files.root.appendingPathComponent(path)) else {
            return false
        }
        guard !staysApart(place, from: digest) else {
            return files.write(place.incoming, at: files.freePath(beside: path), id: place.id)
        }
        // Taken for the record's otherwise, the file would go out as an edit of it.
        guard digest == place.agreed.digest || isSameAsBefore(place, digest: digest) else {
            return moveAside(path, entered: entered, for: place)
        }
        if let entered {
            files.store.setEntry(entered, nil)
            files.store.clearPending(entered)
        }
        files.setEntry(place.id, path: path, digest: digest)
        guard digest != place.agreed.digest else {
            return true
        }
        guard let entry = files.store.entry(place.id) else {
            return true
        }
        return applyOverLocal(&place, entry: entry, localDigest: digest)
    }

    /// Moves this Mac's own file at `path` to another name (`nameAside`), as a file of the workspace's own, and puts
    /// `place`'s at the name. Moved, not copied: a window it's open in follows it, where a copy would leave what's typed next
    /// going into the other; and under the record it `entered` as, which `sharing` finds it by. `false` when a move or write
    /// failed.
    private func moveAside(_ path: String, entered: SyncRecordID?, for place: FilePlacement) -> Bool {
        let (files, zone) = (place.files, place.id.zone)
        let spelled = files.onDisk(path)
        guard let moved = files.move(path, to: nameAside(path, entered: entered, files: files)) else {
            return false
        }
        if let workspace = zone.workspace {
            pinsMoved(from: spelled, to: moved, in: workspace)
        }
        files.store.travelledMoved(from: spelled, to: moved, in: zone)
        sendNewFile(at: moved, files: files, zone: zone)
        if let entered {
            files.setEntry(entered, path: moved)
            queueIfDiffering(entered)
        }
        SyncLog.logger.notice("Kept this Mac's version of a file beside another Mac's")
        files.store.noteTookPlace(place.id, at: path)
        return files.write(place.incoming, at: path, id: place.id)
    }

    /// "Name (Conflict from this Mac)" for the file at `path`; "Name (Conflict)" for one that people it's shared with may
    /// see, as this Mac's name can hold the person's: a note about to be shared, or any media, which joins a note's share.
    /// Not "Name 2", which a shared note may link, or someone else's file arriving next have.
    private func nameAside(_ path: String, entered: SyncRecordID?, files: SyncFileWriter) -> String {
        let isSeen = SharedMedia.isMedia(path) || entered.map(files.store.isOffered) == true
        let name = path as NSString
        let stem = SyncFileWriter.copyStem(
            (name.lastPathComponent as NSString).deletingPathExtension,
            labeled: isSeen ? "Conflict" : SyncFileWriter.conflictLabel(from: deviceName),
            pathExtension: name.pathExtension
        )
        let copy = (name.deletingLastPathComponent as NSString).appendingPathComponent(stem)
        return name.pathExtension.isEmpty ? copy : copy + "." + name.pathExtension
    }

    /// Whether the file at `place`'s path, never synced and holding `digest`, keeps its name, the record going beside it.
    /// Someone else's does: with theirs there, what's typed next would go to the people of its share. Not over one that was
    /// the record's before (`isSameAsBefore`); nor, until everything here merged with iCloud, one that holds the same.
    private func staysApart(_ place: FilePlacement, from digest: String) -> Bool {
        guard place.isOthers, !isSameAsBefore(place, digest: digest) else {
            return false
        }
        let state = place.files.store.state
        let merges = !state.wholeFetchApplied || place.id.zone.workspace.map(state.rejoining.contains) == true
        return !(merges && digest == place.agreed.digest)
    }

    /// Whether the file at `place`'s path is the arriving record's own: put back since a compare missed it, or from before
    /// this Mac forgot the zone. One changed since may be another in its place, which matters most for a share's media.
    private func isSameAsBefore(_ place: FilePlacement, digest: String) -> Bool {
        let store = place.files.store
        if let base = store.base(place.id) {
            return digest == base.digest
        }
        guard let prior = store.priorDigest(of: place.target, in: place.id.zone),
              digest == prior || Self.isNote(place) || !Self.isShared(place) else {
            return false
        }
        // A zone made again has records of other names.
        let follows = [place.agreed.digest, place.agreed.origin, place.basedOn].contains(prior)
        return store.wasAgreed(place.id, at: place.target) || !place.isOthers && follows
    }

    private static func isShared(_ place: FilePlacement) -> Bool {
        place.agreed.shareName != nil || place.agreed.parent != nil
    }

    private static func isNote(_ place: FilePlacement) -> Bool {
        MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: place.target))
    }
}
