import CryptoKit
import Foundation

/// One transfer's files: the images that go with it and where each lands, and how each travelling document's
/// destinations change (`AssetAwareMover`).
///
/// Paths stay in the form the request gave, so coordinated moves reach the presenters of open files by the paths they
/// know; only comparisons go through `canonicalFilePath`.
struct TransferPlan {
    private struct Placement: Hashable {
        let image: URL
        let directory: URL
    }

    /// A destination as one note writes it: the same text leads elsewhere from each note's folder. A wiki link's target
    /// is apart from a path link's that reads the same.
    private struct Written: Hashable {
        let directory: String
        let destination: String
        let isWiki: Bool

        init(_ destination: String, in document: TravellingDocument, isWiki: Bool = false) {
            directory = document.originDirectory.standardizedFileURL.path
            self.destination = destination
            self.isWiki = isWiki
        }
    }

    let item: URL
    let destination: URL
    let isFolder: Bool
    let request: AssetAwareMover.Request
    /// The transfer's progress, whose cancelling stops it between files until the item goes (`Request.progress`).
    let progress: CopyProgress
    /// Images a single Markdown file carries, by where they are now, to where they land.
    private var carried: [URL: URL] = [:]
    /// Those of `carried` a move takes along rather than copying: nothing else in the workspace may use them.
    private var moving: Set<URL> = []
    /// The images moved so far, from where they were to where they landed, newest last.
    private var moved: [(origin: URL, landing: URL)] = []
    /// Images from outside what moves (or a root note's that it doesn't carry) that a transfer into another workspace
    /// copies beside a document.
    private var outsideCopies: [Placement: URL] = [:]
    /// Landing places that already hold the same image, which nothing is copied over.
    private var reused: Set<URL> = []
    private var planned: Set<String> = []
    private var created: [URL] = []
    /// Outside copies that failed after a folder went, whose references stay as written.
    private var failedCopies: Set<URL> = []
    /// For a folder, each destination its notes write that leads inside it (or to the folder itself, `""`), as each note
    /// writes it, to its path from the folder: taken before the move, since afterwards the old paths lead nowhere. Keyed
    /// by the destination and the note's folder, not the file it resolves to, because resolving a path with `..`
    /// consults the disk, so the same destination resolves differently once the folder is gone; and a path written in
    /// another case (`../trip/B.md` in `Trip`) only matches the folder through the disk. A relative wiki link's target
    /// is keyed apart (`isWiki`), its path to the file it named (a note's, `.md` added, first).
    private var withinItem: [Written: String] = [:]
    private var failedDocuments: Set<URL> = []
    /// The notes landed, as they landed (rewritten or not), for undoing the transfer.
    private var landedNotes: [AssetAwareMover.LandedNote] = []
    /// The move, for its notes' wiki links by name: within a workspace, as a copy's keep leading to what they copied.
    private let wikiMove: LinkFollower.Move?
    /// The moved folder's path past symbolic links, and its identity, for what's inside it (`insidePath`): read once.
    private let itemComponents: [String]
    private let itemIdentity: NSObject?

    init(item: URL, destination: URL, isFolder: Bool, request: AssetAwareMover.Request, progress: CopyProgress) {
        self.item = item
        self.destination = destination
        self.isFolder = isFolder
        self.request = request
        self.progress = progress
        wikiMove = request.mode == .copy || request.crossesWorkspaces ? nil
            : request.root.map { LinkFollower.Move(old: item, new: destination, root: $0) }
        itemComponents = URL(fileURLWithPath: item.canonicalFilePath).pathComponents
        itemIdentity = (try? item.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }

    /// Plans where `document`'s images go. A single file carries only images really inside its folder: one reached
    /// through a symbolic link to somewhere else is referenced where it is. A move takes along those nothing else in the
    /// workspace may use (`ownedImages`) and copies the rest. A note at the workspace's root, whose folder holds every
    /// image there, carries only the ones it owns, and copies of those it names outside its links (front matter), and
    /// points at the others where they are, or copies them into `assets/` in another workspace; a copy of one, which
    /// owns none, points at the rest.
    mutating func add(_ document: TravellingDocument, reading contents: TravellingDocument.Contents) {
        if isFolder {
            noteFolderReferences(of: document, reading: contents)
        }
        // By the file each is, however the note spells it: one spelling moves, and the others are copies of it.
        let (owned, ownNamed) = isFolder ? ([], []) : ownedImages(of: document, reading: contents)
        let atRootCarried = Set(owned.union(ownNamed).compactMap(AssetAwareMover.FileNode.init(of:)))
        let destinations = owned.isEmpty ? [] : Set(MarkdownReferences.candidates(in: String(utf8: contents.bytes)).map(\.destination))
            .union(document.shownSources)
        let isAtRoot = request.root.map { document.originDirectory.canonicalFilePath == $0.canonicalFilePath } == true
        for source in document.shownSources.sorted() {
            guard let image = AssetAwareMover.localFile(source, in: document.originDirectory), AssetAwareMover.isCopyableShownFile(image) else {
                continue
            }
            if isFolder, withinItem[Written(source, in: document)] != nil {
                continue
            }
            // One already inside where the note lands (moving `Index.md` into `Trips`, which holds the image) is
            // pointed at where it is, rather than copied into a mirror of itself.
            let isBeside = !isFolder && AssetAwareMover.isReallyInside(image, document.originDirectory)
                && !AssetAwareMover.isReallyInside(image, document.landingDirectory)
            if isBeside, !isAtRoot || AssetAwareMover.FileNode(of: image).map(atRootCarried.contains) == true {
                guard carried[image] == nil else {
                    continue
                }
                let path = AssetAwareMover.relativePath(of: image, from: document.originDirectory)
                let landing = landingPlace(for: image, at: document.landingDirectory.appendingPathComponent(path))
                carried[image] = landing
                if owned.contains(image), Self.leadThere(destinations, to: image, landing: landing, for: document) {
                    moving.insert(image)
                }
            } else if request.crossesWorkspaces || request.copyingOut.contains(image.standardizedFileURL.path.lowercased()) {
                let placement = Placement(image: image, directory: document.landingDirectory)
                guard outsideCopies[placement] == nil else {
                    continue
                }
                let folder = document.landingDirectory.appendingPathComponent(AssetImporter.folderName, isDirectory: true)
                let name = AssetImporter.sanitizedStem(image.deletingPathExtension().lastPathComponent)
                let pathExtension = image.pathExtension.isEmpty ? "" : "." + image.pathExtension.lowercased()
                outsideCopies[placement] = landingPlace(for: image, at: folder.appendingPathComponent(name + pathExtension))
            }
        }
    }

    /// Copies or moves a file's images, then moves or copies the item; a folder goes first, since its images land
    /// inside it. If a file's images or the item fail, or the transfer is cancelled before the item goes, the copies
    /// made so far are removed and the images moved go back; an image a folder's file needs from outside that fails to
    /// copy leaves that file's reference to it as written.
    mutating func copyImagesAndTransferItem() throws {
        let copies = carried.map { ($0.key, $0.value) } + outsideCopies.map { ($0.key.image, $0.value) }
        do {
            if !isFolder {
                // The copies first, from images all still in place (one spelled two ways is a copy and a move).
                for (image, landing) in copies where !reused.contains(landing) && !moving.contains(image) {
                    try checkCancelled()
                    try copy(image, to: landing)
                }
                for (image, landing) in copies where !reused.contains(landing) && moving.contains(image) {
                    try checkCancelled()
                    try makeFolders(for: landing)
                    // Back, should it go, by its name on disk, which the note may spell in another case.
                    let name = (try? image.resourceValues(forKeys: [.nameKey]))?.name ?? image.lastPathComponent
                    let origin = image.deletingLastPathComponent().appendingPathComponent(name)
                    try CoordinatedFiles.move(image, to: landing)
                    moved.append((origin, landing))
                }
            }
            switch request.mode {
            case .move:
                try CoordinatedFiles.move(item, to: destination, progress: progress)
            case .copy:
                try copyItem()
            }
        } catch {
            // One that won't move back is copied back, so the note that stays still shows it.
            for (image, landing) in moved.reversed() where (try? CoordinatedFiles.move(landing, to: image)) == nil {
                try? CoordinatedFiles.copy(landing, to: image)
            }
            moved = []
            Self.removeCreated(created)
            throw progress.isCancelled ? CancellationError() : error
        }
        if isFolder {
            for (image, landing) in copies where !reused.contains(landing) {
                do {
                    try copy(image, to: landing)
                } catch {
                    failedCopies.insert(landing)
                }
            }
        }
    }

    /// Rewrites the landed `document`'s destinations; returns whether every one that changed was rewritten. Read
    /// again where it landed, it's written over only if it still holds what was planned from: anyone who changed the
    /// file meanwhile keeps their change.
    mutating func rewrite(_ document: TravellingDocument) -> Bool {
        // Never through a symbolic link, which would change the file it leads to; a folder's links never travel as
        // documents, so this only holds the line.
        guard (try? document.landing.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
              let landed = try? MarkdownFileStore.read(document.landing, keys: request.rewrites?.keys),
              SHA256.hash(data: landed.source.bytes) == document.digest else {
            failedDocuments.insert(document.landing)
            return false
        }
        // A copy for the wiki links' re-aiming, which outlives this call's borrow of the plan.
        let plan = self
        let rewrite = MarkdownReferences.rewrite(
            landed.source.bytes,
            { transformed($0, in: document) },
            wiki: { plan.wikiTransformed($0, in: document) }
        )
        let missedCopy = document.shownSources.contains { source in
            guard let image = AssetAwareMover.localFile(source, in: document.originDirectory),
                  let copy = outsideCopies[Placement(image: image, directory: document.landingDirectory)] else {
                return false
            }
            return failedCopies.contains(copy)
        }
        let isComplete = rewrite.skipped.isEmpty && !missedCopy
        if rewrite.isChanged {
            request.rewrites?.expect(
                rewriting: landed.source.bytes, into: rewrite.bytes, at: document.landing, renames: rewrite.renames,
                isLocked: landed.form.key != nil
            )
            let expectation = LinkFollower.expectation(for: landed)
            let written = try? MarkdownFileStore.write(rewrite.bytes, as: landed.form, to: document.landing, expecting: expectation)
            guard written != nil else {
                failedDocuments.insert(document.landing)
                landedNotes.append(AssetAwareMover.LandedNote(url: document.landing, bytes: landed.source.bytes, reversal: .none))
                return false
            }
            landedNotes.append(AssetAwareMover.LandedNote(
                url: document.landing, bytes: rewrite.bytes, reversal: rewrite.reversal, wikiTargets: rewrite.wikiTargets
            ))
        } else {
            landedNotes.append(AssetAwareMover.LandedNote(url: document.landing, bytes: landed.source.bytes, reversal: .none))
        }
        if !isComplete {
            failedDocuments.insert(document.landing)
        }
        return isComplete
    }

    /// What undoing this transfer needs, once its item went and its notes were rewritten; `linkTarget` is what the item,
    /// a symbolic link, led to as it was, and `unread` are where the notes it couldn't read landed.
    func undo(linkTarget: String?, unread: [URL]) -> AssetAwareMover.Undo {
        let made = Set(created)
        // Each copy with the folder of the note it was made for.
        let copies = carried.values.filter(made.contains).map { ($0, destination.deletingLastPathComponent()) }
            + outsideCopies.filter { made.contains($0.value) }.map { ($0.value, $0.key.directory) }
        let lockedNotes = unread.filter(MarkdownFileStore.isLocked)
        return AssetAwareMover.Undo(
            mode: request.mode,
            item: item,
            destination: destination,
            notes: landedNotes,
            locked: request.mode == .move ? lockedNotes.compactMap(AssetAwareMover.LockedNote.init) : [],
            landedLocked: !lockedNotes.isEmpty,
            copies: copies.compactMap { AssetAwareMover.LandedFile(url: $0.0, noteFolder: $0.1) },
            moved: moved.map {
                AssetAwareMover.MovedFile(origin: $0.origin, landing: $0.landing, noteFolder: destination.deletingLastPathComponent())
            },
            folders: created.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true },
            linkTarget: linkTarget,
            landedLinkTarget: linkTarget == nil ? nil : try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path),
            tree: request.mode == .copy ? AssetAwareMover.tree(of: destination, known: landedDigests, keys: request.rewrites?.keys) : [:],
            landedIdentity: request.mode == .move ? FileIdentity(of: destination) : nil,
            landedMarkdown: request.mode == .move && isFolder ? Set(AssetAwareMover.markdownFiles(in: destination)) : nil,
            root: wikiMove == nil ? nil : request.root
        )
    }

    /// The digests of the notes landed, as written, by their paths in what landed (`""` for a note copied alone), so a
    /// copy's tree needn't read them again (`AssetAwareMover.tree(of:known:)`).
    private var landedDigests: [String: Data] {
        Dictionary(landedNotes.map { note in
            let path = AssetAwareMover.relativePath(of: note.url, from: destination)
            return (path == "." ? "" : path, note.digest)
        }) { $1 }
    }

    /// What a wiki link's `target`, written in `document`, becomes once it lands: one opening `./` or `../` is from the
    /// note's folder, so it's re-aimed as a path link is (`transformed`), still opening so; one by name, which Obsidian
    /// finds anywhere in the vault, follows only when it led to what moved (a moved folder's notes naming each other
    /// through its old place), as other notes' do (`LinkFollower.Move.wikiDestination`).
    private func wikiTransformed(_ target: String, in document: TravellingDocument) -> String? {
        let written = target.trimmingCharacters(in: .whitespaces)
        guard written.hasPrefix("./") || written.hasPrefix("../") else {
            return wikiMove?.wikiDestination(for: target, in: document.landingDirectory, byNameOnly: true)
        }
        let keepsExtension = written.lowercased().hasSuffix(".md")
        // Inside a moved folder, as its notes named it before the move: where the folder landed (`Alpha 2`, beside
        // another), as its path links do.
        if isFolder, let inside = withinItem[Written(written, in: document, isWiki: true)] {
            let landed = destination.appendingPathComponent(inside).standardizedFileURL
            // Written so it still leads there (`./sub/../B`), it stays as written.
            let named = inside.lowercased().hasSuffix(".md") && !keepsExtension ? written + ".md" : written
            guard document.landingDirectory.appendingPathComponent(named).standardizedFileURL.path != landed.path else {
                return nil
            }
            var path = AssetAwareMover.composed(AssetAwareMover.relativePath(of: landed, from: document.landingDirectory))
            if !keepsExtension, path.lowercased().hasSuffix(".md") {
                path = String(path.dropLast(3))
            }
            path = path.hasPrefix("./") || path.hasPrefix("../") ? path : "./" + path
            return path == written ? nil : target.replacingOccurrences(of: written, with: path)
        }
        // The file it names, as it was: a note's with `.md` added first, as Obsidian reads it, or the name as written;
        // never a folder, which Obsidian doesn't link.
        for candidate in keepsExtension ? [written] : [written + ".md", written] {
            let encoded = AssetAwareMover.encoded(candidate)
            guard let file = AssetAwareMover.localFile(encoded, in: document.originDirectory) else {
                continue
            }
            let isFile = (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            guard carried[file] != nil || file.path == document.origin.standardizedFileURL.path || isFile else {
                continue
            }
            guard let rewritten = transformed(encoded, in: document) else {
                return nil
            }
            var path = rewritten.removingPercentEncoding ?? rewritten
            if candidate != written, path.lowercased().hasSuffix(".md") {
                path = String(path.dropLast(3))
            }
            path = path.hasPrefix("./") || path.hasPrefix("../") ? path : "./" + path
            return target.replacingOccurrences(of: written, with: path)
        }
        return nil
    }

    /// What `destination`, written in `document`, becomes once it lands; `nil` when it stays as written.
    private func transformed(_ destination: String, in document: TravellingDocument) -> String? {
        guard let file = AssetAwareMover.localFile(destination, in: document.originDirectory) else {
            return nil
        }
        let target: URL
        if let landing = carried[file] {
            target = landing
        } else if isFolder, let inside = withinItem[Written(destination, in: document)] {
            // Inside a moved folder, or the folder itself: a path that climbs out and back in through its old name needs
            // its new one.
            target = inside.isEmpty ? self.destination : self.destination.appendingPathComponent(inside)
        } else if file.path == document.origin.standardizedFileURL.path {
            target = document.landing
        } else if let copy = outsideCopies[Placement(image: file, directory: document.landingDirectory)] {
            guard !failedCopies.contains(copy) else {
                return nil
            }
            target = copy
        } else if !FileManager.default.fileExists(atPath: file.path), let landed = AssetAwareMover.landing(of: file, among: request.earlier) {
            // Gone with an item moved before this one: it leads where that went, under the name it took there.
            target = landed
        } else if request.crossesWorkspaces || !FileManager.default.fileExists(atPath: file.path) {
            return nil
        } else {
            target = file
        }
        let (path, suffix) = AssetAwareMover.splitPath(destination.trimmingCharacters(in: .whitespaces))
        let written = document.landingDirectory.appendingPathComponent(path.removingPercentEncoding ?? path).standardizedFileURL
        guard written.path != target.standardizedFileURL.path else {
            return nil
        }
        let relative = AssetAwareMover.encoded(AssetAwareMover.relativePath(of: target, from: document.landingDirectory))
        // A folder written with its slash keeps it.
        return relative + (path.hasSuffix("/") && !relative.hasSuffix("/") ? "/" : "") + suffix
    }

    /// `preferred`, or, when a different file already holds it or it's reserved, the first free `name-2.png`-style name beside it. A
    /// file there with the same contents is used as it is.
    private mutating func landingPlace(for image: URL, at preferred: URL) -> URL {
        let folder = preferred.deletingLastPathComponent()
        let stem = preferred.deletingPathExtension().lastPathComponent
        let pathExtension = preferred.pathExtension.isEmpty ? "" : "." + preferred.pathExtension
        var candidate = preferred
        var counter = 2
        while true {
            let key = candidate.standardizedFileURL.path.lowercased()
            if !planned.contains(key) {
                if let occupant = occupant(of: candidate) {
                    let isReusable = !request.copyingOut.contains(occupant.standardizedFileURL.path.lowercased())
                    if isReusable, occupant.canonicalFilePath == image.canonicalFilePath
                        || FileManager.default.contentsEqual(atPath: occupant.path, andPath: image.resolvingSymlinksInPath().path) {
                        reused.insert(candidate)
                        break
                    }
                } else if request.reserved?.reserves(candidate) != true {
                    break
                }
            }
            candidate = folder.appendingPathComponent("\(stem)-\(counter)\(pathExtension)")
            counter += 1
        }
        planned.insert(candidate.standardizedFileURL.path.lowercased())
        return candidate
    }

    /// The file that will be at `landing` once the item goes, if any. Inside a folder that moves, that's whatever the
    /// folder brings to that place (planned before the move, nothing is there yet); anywhere else, what's there now.
    private func occupant(of landing: URL) -> URL? {
        var place = landing
        if isFolder, AssetAwareMover.isInside(landing, destination) {
            place = item.appendingPathComponent(AssetAwareMover.relativePath(of: landing, from: destination))
        }
        return FileManager.default.fileExists(atPath: place.path) ? place : nil
    }

    /// Records where `document`'s references inside the moved folder lead (`withinItem`), every one the scan or the
    /// parse finds.
    private mutating func noteFolderReferences(of document: TravellingDocument, reading contents: TravellingDocument.Contents) {
        let text = String(utf8: contents.bytes)
        let destinations = Set(MarkdownReferences.candidates(in: text).map(\.destination))
            .union(MarkdownReferences.destinationCounts(in: contents.parsed).keys)
        for destination in destinations where withinItem[Written(destination, in: document)] == nil {
            guard let file = AssetAwareMover.localFile(destination, in: document.originDirectory), let inside = insidePath(of: file) else {
                continue
            }
            withinItem[Written(destination, in: document)] = inside
        }
        // A relative wiki link, as the file it names: a note's, `.md` added, first; never a folder.
        for link in MarkdownReferences.wikiCandidates(in: text) {
            let written = link.destination.trimmingCharacters(in: .whitespaces)
            guard written.hasPrefix("./") || written.hasPrefix("../") else {
                continue
            }
            let candidates = written.lowercased().hasSuffix(".md") ? [written] : [written + ".md", written]
            let named = candidates.lazy.compactMap { AssetAwareMover.localFile(AssetAwareMover.encoded($0), in: document.originDirectory) }
                .first { (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            if let named, let inside = insidePath(of: named) {
                withinItem[Written(written, in: document, isWiki: true)] = inside
            }
        }
    }

    /// `file`'s path inside the moved folder (`""` for the folder itself); `nil` outside it. Spelled in another case,
    /// it's the same folder only on a volume that ignores case, which the disk says.
    private func insidePath(of file: URL) -> String? {
        let folder = itemComponents
        let components = URL(fileURLWithPath: file.canonicalFilePath).pathComponents
        let prefix = Array(components.prefix(folder.count))
        guard prefix.count == folder.count, zip(prefix, folder).allSatisfy({ $0.caseInsensitiveCompare($1) == .orderedSame }) else {
            return nil
        }
        if prefix != folder {
            let candidate = URL(fileURLWithPath: NSString.path(withComponents: prefix))
            let identity = (try? candidate.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
            guard let identity, let itemIdentity, identity.isEqual(itemIdentity) else {
                return nil
            }
        }
        return components.dropFirst(folder.count).joined(separator: "/")
    }

    /// Copies `image` to `landing`, making the folders it needs; records what it made, so a failure can remove it.
    private mutating func copy(_ image: URL, to landing: URL) throws {
        try makeFolders(for: landing)
        try CoordinatedFiles.copy(image.resolvingSymlinksInPath(), to: landing)
        created.append(landing)
    }

    /// Whether each of `destinations` that leads to `image` from `document`'s folder, as written, leads to `landing` from
    /// where the note lands: the move needs no rewrite for it, which the re-parse check could refuse, leaving a link to
    /// where the image was (one climbing out and back in, `../Notes/assets/p.png`, or a landing numbered `p-2.png`).
    private static func leadThere(_ destinations: Set<String>, to image: URL, landing: URL, for document: TravellingDocument) -> Bool {
        let node = AssetAwareMover.FileNode(of: image)
        return destinations.allSatisfy { destination in
            guard let file = AssetAwareMover.localFile(destination, in: document.originDirectory), AssetAwareMover.FileNode(of: file) == node else {
                return true
            }
            return AssetAwareMover.localFile(destination, in: document.landingDirectory)?.standardizedFileURL.path == landing.standardizedFileURL.path
        }
    }

    /// Makes the folders `landing` needs, recording each, so a failure can remove it.
    private mutating func makeFolders(for landing: URL) throws {
        var missing: [URL] = []
        var current = landing.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: current.path) {
            missing.append(current)
            current = current.deletingLastPathComponent()
        }
        for folder in missing.reversed() {
            try CoordinatedFiles.makeFolder(folder, intermediates: false)
            created.append(folder)
        }
    }

    /// The images `document` shows from its own folder that a move takes along rather than copying: those it may own
    /// (`AssetAwareMover.ownable`), that nothing else in the workspace may use (`AssetAwareMover.unshared`), and that
    /// the note itself shows only through links from its folder, which its rewrite follows (`AssetAwareMover.shown`),
    /// not by a path from the root, an absolute one, or a name elsewhere (front matter, a wiki embed); and those it
    /// names so. None owned for a copy, or for a move while a note in the workspace isn't on disk
    /// (`Request.unsavedNotes`); neither without the workspace's folder to look through.
    private func ownedImages(
        of document: TravellingDocument,
        reading contents: TravellingDocument.Contents
    ) -> (owned: Set<URL>, named: Set<URL>) {
        guard let root = request.root else {
            return ([], [])
        }
        let images = AssetAwareMover.ownable(document.shownSources, in: document.originDirectory)
            .filter { !AssetAwareMover.isReallyInside($0, document.landingDirectory) }
        let ownNamed = Set(AssetAwareMover.shown(
            Array(images), in: String(utf8: contents.bytes), at: document.originDirectory, root: root, isMoving: true
        ))
        guard request.mode == .move else {
            return ([], ownNamed)
        }
        let owned = AssetAwareMover.unshared(
            images.subtracting(ownNamed), besides: document.origin, in: root, unsaved: request.unsavedNotes, keys: request.rewrites?.keys
        )
        return (owned, ownNamed)
    }
}
