import Foundation

/// Naming rules shared by new files and folders, renames, workspace folders, and auto-naming.
public enum FileNames {
    /// `stem.pathExtension`, or the first `stem N.pathExtension` (N ≥ 2) that names nothing else in `directory`.
    ///
    /// `excluding` is the item being renamed: its own name never counts as taken, so renaming `trip.md` to `Trip.md`
    /// works on a case-insensitive volume, where both names are the same file. `taken` names more that do, as items not
    /// there yet.
    public static func unique(
        stem: String,
        pathExtension: String,
        in directory: URL,
        excluding: URL? = nil,
        taken: (URL) -> Bool = { _ in false }
    ) -> URL {
        var candidate = url(stem: stem, pathExtension: pathExtension, in: directory)
        var counter = 2
        while isTaken(candidate, excluding: excluding) || taken(candidate) {
            candidate = url(stem: "\(stem) \(counter)", pathExtension: pathExtension, in: directory)
            counter += 1
        }
        return candidate
    }

    /// Whether `stem` is `base` or `base N` (N ≥ 2), the names `unique` hands out for `base`. Auto-naming keeps a
    /// file at `Trip 2.md` while its title is still "Trip", rather than flipping it between names.
    public static func isVariant(_ stem: String, of base: String) -> Bool {
        guard stem.hasPrefix(base) else {
            return false
        }
        let rest = stem.dropFirst(base.count)
        if rest.isEmpty {
            return true
        }
        guard rest.first == " ", let number = Int(rest.dropFirst()), String(number) == rest.dropFirst() else {
            return false
        }
        return number >= 2
    }

    /// `name` without the marks it starts with that join what's before them, as an emoji's leftover U+FE0F does: they'd join
    /// the `/` in a path, which sync then refuses (`SyncFileWriter.isValidPath`). Spaces go too, as a mark can follow one, and
    /// with `orDots`, dots.
    static func withoutLeadingMarks(_ name: String, orDots: Bool = false) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.drop {
            $0.properties.isWhitespace || $0 == "\u{200B}" || orDots && $0 == "." || "/\($0)".first != "/"
        }))
    }

    /// Whether anything is at `url`, a symbolic link counting as itself, unfollowed: one leading nowhere from where it
    /// is (out of the Trash, say) is still there.
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// Whether something already exists at `candidate`, other than `excluding` itself. Symlinks count without being
    /// followed, so a broken one still holds its name.
    static func isTaken(_ candidate: URL, excluding: URL?) -> Bool {
        guard (try? FileManager.default.attributesOfItem(atPath: candidate.path)) != nil else {
            return false
        }
        guard let excluding else {
            return true
        }
        return !isSameItem(candidate, excluding)
    }

    private static func isSameItem(_ lhs: URL, _ rhs: URL) -> Bool {
        // Fresh URLs: resource values are cached per URL instance, and these must describe the disk as it is now.
        let first = try? URL(fileURLWithPath: lhs.path).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let second = try? URL(fileURLWithPath: rhs.path).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        guard let first, let second else {
            return false
        }
        return first.isEqual(second)
    }

    private static func url(stem: String, pathExtension: String, in directory: URL) -> URL {
        let name = pathExtension.isEmpty ? stem : "\(stem).\(pathExtension)"
        return directory.appendingPathComponent(name, isDirectory: pathExtension.isEmpty)
    }
}
