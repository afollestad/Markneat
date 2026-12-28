import Foundation

/// Reads and writes the files a sync store's records hold under one folder, every write and move coordinated so an open
/// document follows; a write records its record's entry, so the next compare finds nothing new.
@MainActor
struct SyncFileWriter {
    let store: SyncBaseStore
    let root: URL
    let trash: any FileTrashing
    /// `SyncMachine.marksDownload`.
    var marksDownload: ((URL) -> Void)?
    /// Whether what it saves is someone else's file (`SyncRecord.isOthersFile`).
    var isOthersFile = false
    /// Says what went wrong, for Settings.
    let report: (String) -> Void
    /// Told of a locked note written where none was.
    let locked: (URL) -> Void

    /// The digest of the file `entry` names as it is now, computed again only when it changed since it was last read,
    /// or `nil` when it's gone.
    func currentDigest(of entry: SyncBaseStore.Entry, id: SyncRecordID) -> String? {
        let url = root.appendingPathComponent(entry.path)
        guard let item = WorkspaceScanner.item(at: url, path: entry.path), !item.isFolder else {
            return nil
        }
        if item.size == entry.size, item.modified == entry.modified, item.fileID == entry.fileID, let digest = entry.digest {
            return digest
        }
        guard let digest = SyncDigest.ofFile(url) else {
            return nil
        }
        store.setEntry(id, .init(item, at: entry.path, digest: digest))
        return digest
    }

    /// `false` when `data` couldn't be written, as for a locked file or a full disk, or past a link out of the folder.
    func write(_ data: Data, at path: String, id: SyncRecordID) -> Bool {
        let url = root.appendingPathComponent(path)
        let locks = LockedNoteEnvelope.isLocked(data) && !MarkdownFileStore.isLocked(url)
        let mark = Self.downloadMark(of: url)
        do {
            try check(path)
            try CoordinatedFiles.makeFolder(url.deletingLastPathComponent())
            try CoordinatedFiles.write(data, to: url)
        } catch {
            report("Markneat couldn't save “\(url.lastPathComponent)” from another device. It tries again with the next sync.")
            return false
        }
        if isOthersFile {
            markDownload(url)
        } else if let mark {
            // Replacing the file drops it, though what someone else wrote may still be there.
            mark.withUnsafeBytes { _ = setxattr(url.path, Self.downloadMarkName, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        }
        setEntry(id, path: path, digest: SyncDigest.of(data))
        if locks {
            locked(url)
        }
        return true
    }

    /// Not a note: it opens here, and people send theirs on.
    private func markDownload(_ url: URL) {
        if let marksDownload, !MarkdownFileTypes.isMarkdown(url) {
            marksDownload(url)
            markPackages(around: url)
        }
    }

    private func markPackages(around url: URL, besides known: [URL] = []) {
        if let marksDownload {
            Self.packages(around: url, in: root).filter { !known.contains($0) }.forEach(marksDownload)
        }
    }

    /// The packages (`.workflow`) in `root` that `url` is in, each of which opens as a file does.
    static func packages(around url: URL, in root: URL) -> [URL] {
        var found: [URL] = []
        var folder = url.deletingLastPathComponent()
        while folder.pathComponents.count > root.pathComponents.count {
            if (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                found.append(folder)
            }
            folder.deleteLastPathComponent()
        }
        return found
    }

    /// Whether the file at `url` has macOS's mark (`SyncMachine.marksDownload`).
    static func isMarkedDownload(_ url: URL) -> Bool {
        getxattr(url.path, downloadMarkName, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    private static let downloadMarkName = "com.apple.quarantine"

    private static func downloadMark(of url: URL) -> Data? {
        let count = getxattr(url.path, downloadMarkName, nil, 0, 0, XATTR_NOFOLLOW)
        guard count > 0 else {
            return nil
        }
        var mark = Data(count: count)
        let read = mark.withUnsafeMutableBytes { getxattr(url.path, downloadMarkName, $0.baseAddress, count, 0, XATTR_NOFOLLOW) }
        return read == count ? mark : nil
    }

    /// `path` as the disk spells what's there (`onDisk(_:in:)`), for telling which record holds it.
    func onDisk(_ path: String) -> String {
        Self.onDisk(path, in: root) ?? path
    }

    /// Throws for a path that leads out of the folder, or is longer whole than the disk takes: an atomic write makes that
    /// file all the same, and nothing in the folder can then be listed.
    private func check(_ path: String) throws {
        guard Self.onDisk(path, in: root) != nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let top = Self.canonicalPath(root.resolvingSymlinksInPath()) ?? root.path
        guard (top + "/" + path).decomposedStringWithCanonicalMapping.utf8.count < Int(PATH_MAX) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
    }

    /// Saves `data`, `editor`'s version of the file at `path`, beside it as "Name (Conflict from <editor>)", returning the copy's
    /// path, which has no record yet; `nil` when it couldn't be written. `isTheirs` when it's the version that arrived.
    func writeConflictCopy(_ data: Data, beside path: String, from editor: String?, isTheirs: Bool = false) -> String? {
        let copy = writeCopy(data, beside: path, labeled: Self.conflictLabel(from: editor))
        if isTheirs, isOthersFile, let copy {
            markDownload(root.appendingPathComponent(copy))
        }
        return copy
    }

    /// Saves `data` beside the file at `path` as "Name (label)", returning the copy's path; `nil` when it couldn't be
    /// written. Where that file is marked as a download, so is a copy of what someone else saved.
    func writeCopy(_ data: Data, beside path: String, labeled label: String) -> String? {
        let url = root.appendingPathComponent(path)
        let stem = Self.copyStem(url.deletingPathExtension().lastPathComponent, labeled: label, pathExtension: url.pathExtension)
        let copy = FileNames.unique(stem: stem, pathExtension: url.pathExtension, in: url.deletingLastPathComponent())
        let copyPath = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(copy.lastPathComponent)
        do {
            try check(copyPath)
            try CoordinatedFiles.write(data, to: copy)
        } catch {
            report("Markneat couldn't save a copy of “\(url.lastPathComponent)”. It tries again with the next sync.")
            return nil
        }
        if Self.isMarkedDownload(url) {
            markDownload(copy)
        }
        return copyPath
    }

    /// Whether a conflict copy from `editor` holding `digest` is beside `path` already (`writeConflictCopy`).
    func hasConflictCopy(of digest: String, beside path: String, from editor: String?) -> Bool {
        hasCopy(of: digest, beside: path, labeled: Self.conflictLabel(from: editor))
    }

    /// Whether a copy labeled `label` holding `digest` is beside `path` already (`writeCopy`).
    func hasCopy(of digest: String, beside path: String, labeled label: String) -> Bool {
        Self.copy(of: digest, beside: root.appendingPathComponent(path), labeled: label) != nil
    }

    /// The copy of the file at `url` labeled `label` that holds `digest`, beside it.
    nonisolated static func copy(of digest: String, beside url: URL, labeled label: String) -> URL? {
        let stem = copyStem(url.deletingPathExtension().lastPathComponent, labeled: label, pathExtension: url.pathExtension)
        let folder = url.deletingLastPathComponent()
        let siblings = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let copy = siblings.first { sibling in
            sibling.pathExtension == url.pathExtension && FileNames.isVariant(sibling.deletingPathExtension().lastPathComponent, of: stem)
                && SyncDigest.ofFile(sibling) == digest
        }
        // The listing can spell the folder's path another way, and `==` would then call one file two.
        return copy.map { FileNames.url(stem: $0.deletingPathExtension().lastPathComponent, pathExtension: $0.pathExtension, in: folder) }
    }

    /// "Conflict from <editor>", the name shortened; a device's or person's name can hold `/` or `:`, which a file name can't.
    nonisolated static func conflictLabel(from editor: String?) -> String {
        // By scalar: a `/` that a combining mark follows isn't found otherwise.
        let scalars = (editor ?? "").unicodeScalars.map { ["/", ":", "\0"].contains($0) ? "-" : $0 }
        var name = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = "another device"
        }
        while name.utf8.count > 60 {
            name.removeLast()
        }
        return "Conflict from \(name)"
    }

    /// "Stem (label)", shortened to leave a name any file system takes (255 bytes) with its extension and a " N" to make
    /// it unique.
    nonisolated static func copyStem(_ stem: String, labeled label: String, pathExtension: String) -> String {
        let suffix = " (\(label))"
        let room = 255 - (pathExtension.isEmpty ? 0 : pathExtension.utf8.count + 1) - 4 - suffix.utf8.count
        var shortened = stem
        while shortened.utf8.count > room, !shortened.isEmpty {
            shortened.removeLast()
        }
        return shortened + suffix
    }

    /// Moves the item at `old` to `new`, or a free name beside it when something else holds `new` (a rename that changes
    /// only case keeps it), returning where it went; `nil` when it couldn't be moved.
    func move(_ old: String, to new: String) -> String? {
        let source = root.appendingPathComponent(old)
        let isTaken = FileNames.isTaken(root.appendingPathComponent(new), excluding: source)
        let destination = isTaken ? freePath(beside: new, excluding: source) : new
        let target = root.appendingPathComponent(destination)
        do {
            try check(destination)
            let packages = Self.packages(around: source, in: root)
            try CoordinatedFiles.makeFolder(target.deletingLastPathComponent())
            try CoordinatedFiles.move(source, to: target)
            if isOthersFile, source.pathExtension.lowercased() != target.pathExtension.lowercased() {
                // Leave to open it was for what it was.
                markDownload(target)
            } else if Self.isMarkedDownload(target) {
                // Marked afresh, it would lose the person's leave to open it, as would a package it was in.
                markPackages(around: target, besides: packages)
            }
            return destination
        } catch {
            report("Markneat couldn't move “\(source.lastPathComponent)” as another device did. It tries again with the next sync.")
            return nil
        }
    }

    /// `path`, or the first `name N` beside it that holds nothing but `excluding`, and that no path in `avoiding`
    /// (lowercased, as items arriving) names.
    func freePath(beside path: String, excluding: URL? = nil, avoiding: Set<String> = []) -> String {
        let url = root.appendingPathComponent(path)
        let parent = (path as NSString).deletingLastPathComponent
        let inParent = { (name: String) in parent.isEmpty ? name : parent + "/" + name }
        let free = FileNames.unique(
            stem: url.deletingPathExtension().lastPathComponent,
            pathExtension: url.pathExtension,
            in: url.deletingLastPathComponent(),
            excluding: excluding
        ) { avoiding.contains(inParent($0.lastPathComponent).lowercased()) }
        return inParent(free.lastPathComponent)
    }

    /// Records the file at `path` as `id`'s entry, as it is on disk now.
    func setEntry(_ id: SyncRecordID, path: String, digest: String? = nil) {
        let url = root.appendingPathComponent(path)
        let item = WorkspaceScanner.item(at: url, path: path)
        // Edited since it was last read, the file holds something else.
        let entry = store.entry(id).flatMap { $0.size == item?.size && $0.modified == item?.modified ? $0 : nil }
        let known = digest ?? entry?.digest ?? SyncDigest.ofFile(url)
        store.setEntry(id, .init(item, at: path, digest: known))
    }

    /// Another device's deletion of `id`'s file, which `entry` holds here: it goes to the Trash, and its entry with it,
    /// unless it's open with unsaved edits or changed since `agreed`, which wins over the deletion, or it's past a link and
    /// so the person's own. `false` when it stays.
    func trashUnchanged(_ id: SyncRecordID, entry: SyncBaseStore.Entry, agreed: SyncBaseStore.Base?, hasUnsavedEdits: (URL) -> Bool) -> Bool {
        guard !Self.isPastLink(entry.path, in: root) else {
            return false
        }
        guard let local = currentDigest(of: entry, id: id) else {
            store.setEntry(id, nil)
            return true
        }
        let url = root.appendingPathComponent(entry.path)
        guard let agreed, local == agreed.digest, entry.path == agreed.path, !hasUnsavedEdits(url), (try? trash.trash(url)) != nil else {
            return false
        }
        store.setEntry(id, nil)
        return true
    }

    /// Whether a path from another device stays inside its folder and names something sync would list: relative, with
    /// no empty, `.`, `..`, or hidden component. Read by bytes, as the disk does: in a `Character`, a mark such as U+0600 or
    /// U+0301 hides the `/` or `.` beside it, and what splits the path so would then see fewer components. A name's length is
    /// counted as the disk does, decomposed and in UTF-16 units; the whole path's depends on where the folder is (`check`).
    nonisolated static func isValidPath(_ path: String) -> Bool {
        let slash = UInt8(ascii: "/")
        let path = path.decomposedStringWithCanonicalMapping
        guard path.utf8.count <= 1_024, !path.utf8.contains(0) else {
            return false
        }
        let components = path.utf8.split(separator: slash, omittingEmptySubsequences: false)
        return components.count == path.split(separator: "/", omittingEmptySubsequences: false).count
            && components.allSatisfy { !$0.isEmpty && $0.first != UInt8(ascii: ".") && Substring($0).utf16.count <= 255 }
    }

    /// Whether a symbolic link is at `path`, wherever that leads, as a drive that isn't there.
    nonisolated static func isLink(_ path: String, in root: URL) -> Bool {
        (try? root.appendingPathComponent(path).resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    /// Whether `path` goes through a symbolic link.
    nonisolated static func isPastLink(_ path: String, in root: URL) -> Bool {
        var parent = (path as NSString).deletingLastPathComponent
        // A record's path may be absolute, whose parents end at `/`.
        while !parent.isEmpty, parent != "/" {
            if isLink(parent, in: root) {
                return true
            }
            parent = (parent as NSString).deletingLastPathComponent
        }
        return false
    }

    /// `path` as the disk spells what it opens under `root`, as far as that's there: APFS takes `Paßwords.md` for
    /// `Passwords.md`, which no comparison of strings tells reliably. `nil` when a symbolic link leads it out of `root`.
    nonisolated static func onDisk(_ path: String, in root: URL) -> String? {
        guard let top = canonicalPath(root.resolvingSymlinksInPath()).map({ $0 + "/" }) else {
            return path
        }
        var (found, missing) = (path, "")
        while !found.isEmpty {
            let item = root.appendingPathComponent(found)
            // A link is an item of its own, but what's missing would go where it leads.
            if let real = canonicalPath(missing.isEmpty ? item : item.resolvingSymlinksInPath()) {
                let inside = real.utf8.starts(with: top.utf8) ? String(bytes: real.utf8.dropFirst(top.utf8.count), encoding: .utf8) : nil
                return inside.map { $0 + missing }
            }
            missing = "/" + (found as NSString).lastPathComponent + missing
            found = (found as NSString).deletingLastPathComponent
        }
        return path
    }

    /// Not of a link it ends in, which is an item of its own.
    private nonisolated static func canonicalPath(_ url: URL) -> String? {
        // From its path: a URL keeps what it read before.
        try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
    }
}
