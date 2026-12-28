import Foundation
import MarkneatKit

/// Sketches kept from canvases still open as the app went to the background, where iOS may end it, or as iOS took their
/// window: a file for each, until its canvas closes or the person says what to do with it. Never a locked note's, or a
/// locked image's.
package struct SketchDrafts: Sendable {
    package struct Draft: Codable, Equatable, Sendable {
        package let id: UUID
        /// Strokes and all.
        package let png: Data
        package let size: CGSize
        /// The image in the note it's an edit of; `nil` for a new one.
        package let source: String?

        package init(id: UUID, png: Data, size: CGSize, source: String?) {
            self.id = id
            self.png = png
            self.size = size
            self.source = source
        }
    }

    private struct Kept: Codable {
        /// Its note's path (`name(of:)`).
        var note: String
        /// When its note's file was made, which a save keeps: another file may take the path.
        let noteMade: Date?
        let began: Date
        let draft: Draft
    }

    /// Longer than anyone leaves a note they were drawing in.
    private static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    private let profile: AppStorageProfile

    init(_ profile: AppStorageProfile) {
        self.profile = profile
    }

    /// Keeps `draft` for the note at real path `note`, over what was kept of the same canvas.
    package func keep(_ draft: Draft, of note: String, now: Date = Date()) {
        let before = kept(draft.id)
        try? FileManager.default.createDirectory(at: profile.sketchDraftsDirectory, withIntermediateDirectories: true)
        write(Kept(note: name(of: note), noteMade: before?.noteMade ?? Self.made(note), began: before?.began ?? now, draft: draft))
    }

    /// The first begun of those kept for `note`.
    package func draft(of note: String, now: Date = Date()) -> Draft? {
        let (name, made) = (name(of: note), Self.made(note))
        return all(now: now).filter { $0.note == name && $0.noteMade == made }.min { $0.began < $1.began }?.draft
    }

    package func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(of: id))
    }

    /// The note at real path `note` was locked.
    func removeAll(of note: String) {
        let name = name(of: note)
        for kept in all() where kept.note == name {
            remove(kept.draft.id)
        }
    }

    /// The item at `old` moved to `new`, maybe in another workspace.
    package func itemMoved(from old: URL, to new: URL) {
        itemMoved(from: Self.realPath(old), to: Self.realPath(new))
    }

    /// The same, by real path.
    func itemMoved(from: String, to destination: String) {
        let (from, destination) = (name(of: from), name(of: destination))
        for var kept in all() where kept.note == from || kept.note.hasPrefix(from + "/") {
            kept.note = destination + kept.note.dropFirst(from.count)
            write(kept)
        }
    }

    /// `url`'s item may be gone, and is itself where it's a link, but its folder is there.
    private static func realPath(_ url: URL) -> String {
        FileTreeLister.realPath(of: url.deletingLastPathComponent()) + "/" + url.lastPathComponent
    }

    private static func made(_ note: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: note))?[.creationDate] as? Date
    }

    private func all(now: Date = Date()) -> [Kept] {
        let files = try? FileManager.default.contentsOfDirectory(at: profile.sketchDraftsDirectory, includingPropertiesForKeys: nil)
        return (files ?? []).compactMap { file in
            guard let kept = Self.read(file) else {
                return nil
            }
            guard now.timeIntervalSince(kept.began) < Self.lifetime else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            return kept
        }
    }

    private func kept(_ id: UUID) -> Kept? {
        Self.read(url(of: id))
    }

    private static func read(_ file: URL) -> Kept? {
        (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode(Kept.self, from: $0) }
    }

    private func write(_ kept: Kept) {
        try? PropertyListEncoder().encode(kept).write(to: url(of: kept.draft.id), options: .atomic)
    }

    private func url(of id: UUID) -> URL {
        profile.sketchDraftsDirectory.appendingPathComponent(id.uuidString + ".plist")
    }

    /// `note`'s path below the app's own folder, which iOS moves.
    private func name(of note: String) -> String {
        let root = FileTreeLister.realPath(of: profile.applicationSupportDirectory)
        return note.hasPrefix(root + "/") ? String(note.dropFirst(root.count)) : note
    }
}
