import Foundation

/// Which of a moving note's images another file in its workspace may use (`unshared`), so the move takes the rest along
/// rather than leaving a copy behind that nothing shows.
extension AssetAwareMover {
    /// Files other than notes whose text may name an image: Obsidian canvases, and web pages.
    private static let showingExtensions: Set<String> = ["canvas", "html", "htm"]

    /// A file as the disk knows it, past symbolic links, however a path spells it (in another case, or through a folder
    /// linked in).
    struct FileNode: Hashable {
        let device: Int32
        let number: UInt64

        init?(of url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                return nil
            }
            device = info.st_dev
            number = info.st_ino
        }
    }

    /// An image a scan looks for: the file it is, how a text may spell its name, and the bytes every spelling of its
    /// name holds one of (`LinkFollower.needles`).
    struct Sought {
        let url: URL
        let node: FileNode?
        let spellings: Set<String>
        let needles: [[UInt8]]

        init(_ url: URL) {
            self.url = url
            node = FileNode(of: url)
            spellings = AssetAwareMover.spellings(of: url.lastPathComponent)
            needles = LinkFollower.needles(for: url.deletingPathExtension().lastPathComponent)
        }
    }

    /// Of `images`, those nothing in the workspace at `root` but `note` may use: no note, canvas, or web page shows one
    /// (`shown`), and no symbolic link leads to one. A file that merely mentions one costs only a copy. Empty when one
    /// of those files can't be read (evicted to iCloud, too large, unreadable, not text it can decode whole, a locked
    /// note `keys` can't open), is one of the notes whose edits aren't on disk (`unsaved`), or one of its folders can't be
    /// listed, as any image may be its. Lists the workspace as Obsidian does (`LinkFollower.listing`), folders linked in
    /// included, tools' folders (`unwalkedFolders`) left out. One image spelled two ways comes back once.
    /// `skippingUnread` takes a file it can't read, or a folder it can't list, to show none, as undoing a move does:
    /// there, keeping one would leave a copy behind at each undo while a workspace holds an evicted note.
    /// `skippingLocked` takes locked notes to show none, as sealing an image does: they still show it sealed.
    static func unshared(
        _ images: Set<URL>,
        besides note: URL,
        in root: URL,
        unsaved: [URL] = [],
        skippingUnread: Bool = false,
        skippingLocked: Bool = false,
        keys: NoteKeyring?
    ) -> Set<URL> {
        var remaining = sought(images)
        // One in the workspace by its path, as it's written or past links, though gone from there (it may be saved
        // again), or by its file below.
        let spelled = root.standardizedFileURL.path + "/"
        let isInside = { (url: URL) in url.standardizedFileURL.path.hasPrefix(spelled) || DocumentSessionRegistry.isAt(url, orWithin: root) }
        guard !remaining.isEmpty, !unsaved.contains(where: isInside) else {
            return []
        }
        let noteNode = FileNode(of: note)
        // By the file, as the listing may reach one through a folder linked in.
        let unsavedNodes = Set(unsaved.compactMap(FileNode.init(of:)))
        let listing = LinkFollower.listing(of: root, skipping: unwalkedFolders)
        // A folder it couldn't read may hold anything.
        guard listing.isComplete || skippingUnread else {
            return []
        }
        for place in listing.files {
            let url = root.appendingPathComponent(place.joined(separator: "/"))
            let node = FileNode(of: url)
            if let node, unsavedNodes.contains(node) {
                return []
            }
            // A symbolic link to an image, which moving the image would break (or an image that is one).
            var info = stat()
            if let node, remaining[node] != nil, lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
                remaining[node] = nil
            }
            guard node != noteNode, MarkdownFileTypes.isMarkdown(url) || showingExtensions.contains(url.pathExtension.lowercased()) else {
                continue
            }
            let read = shownImages(in: url, of: Array(remaining.values), root: root, skippingLocked: skippingLocked, keys: keys)
            guard let shown = read ?? (skippingUnread ? [] : nil) else {
                return []
            }
            for node in shown.compactMap(\.node) {
                remaining[node] = nil
            }
            if remaining.isEmpty {
                return []
            }
        }
        return Set(remaining.values.map(\.url))
    }

    /// The images only the note at `note` shows, which go to the Trash with it. As a move's, not those it also names
    /// another way (`shown`): one put back in a taken place is numbered, and only links from its folder follow.
    public static func ownImages(of note: URL, in root: URL, unsaved: [URL], keys: NoteKeyring?) -> [URL] {
        var info = stat()
        guard MarkdownFileTypes.isMarkdown(note), lstat(note.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let (document, contents) = TravellingDocument.read(note, landing: note, keys: keys) else {
            return []
        }
        let images = ownable(document.shownSources, in: document.originDirectory)
        let named = shown(Array(images), in: String(utf8: contents.bytes), at: document.originDirectory, root: root, isMoving: true)
        return unshared(images.subtracting(named), besides: note, in: root, unsaved: unsaved, keys: keys).sorted { $0.path < $1.path }
    }

    /// Of the files a note in `folder` shows (`sources`), those it may own: ordinary files of a shown type
    /// (`isCopyableShownFile`), not links, inside `folder` past every link.
    static func ownable(_ sources: Set<String>, in folder: URL) -> Set<URL> {
        Set(sources.compactMap { source -> URL? in
            guard let image = localFile(source, in: folder), isCopyableShownFile(image), isReallyInside(image, folder) else {
                return nil
            }
            var info = stat()
            return lstat(image.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG ? image : nil
        })
    }

    /// `images` by the file each is, one spelled two ways once.
    private static func sought(_ images: Set<URL>) -> [FileNode: Sought] {
        var sought: [FileNode: Sought] = [:]
        for image in images.sorted(by: { $0.path < $1.path }) {
            let found = Sought(image)
            if let node = found.node, sought[node] == nil {
                sought[node] = found
            }
        }
        return sought
    }

    /// Which of `images` the file at `url`, in the workspace at `root`, may show (`shown`); `nil` when it can't be read
    /// without holding things up, isn't text it can decode whole, or is a locked note `keys` can't open.
    /// `skippingLocked` is `unshared`'s.
    private static func shownImages(in url: URL, of images: [Sought], root: URL, skippingLocked: Bool, keys: NoteKeyring?) -> [Sought]? {
        var info = stat()
        guard stat(url.path, &info) == 0, WorkspaceSearcher.isReadable(info), let read = try? Data(contentsOf: url) else {
            return nil
        }
        guard !skippingLocked || !LockedNoteEnvelope.isLocked(read) else {
            return []
        }
        guard let data = try? MarkdownFileStore.opened(read, with: keys).contents else {
            return nil
        }
        // Skipped unread when it holds none of the names' letters, where its bytes tell; an image whose name has none
        // makes every file read.
        guard images.contains(where: \.needles.isEmpty) || LinkFollower.mayHold(data, any: Array(Set(images.flatMap(\.needles)))) else {
            return []
        }
        // Decoded as a note is, in whatever encoding it's in; one it can't tell may hold anything.
        guard let decoded = try? TextDecoder.decode(data), !decoded.isLossy else {
            return nil
        }
        let text = String(utf8: decoded.utf8)
        // A canvas's strings as JSON reads them (`caf\u00e9.png`, `assets\/p.png`): each a path from the root, whole,
        // or text (a card's `Why? ![[image.png]]` is no path to a folder `Why`).
        if url.pathExtension.lowercased() == "canvas", let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return strings(in: object).flatMap { string -> [Sought] in
                let mentioned = named(images, in: [string])
                let file = root.appendingPathComponent(string)
                var info = stat()
                guard !mentioned.isEmpty, stat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, let node = FileNode(of: file) else {
                    return mentioned
                }
                return mentioned.filter { $0.node == node }
            }
        }
        // A page with a `<base>` reads its links from somewhere else: by name only.
        if !MarkdownFileTypes.isMarkdown(url), LinkFollower.folded(text).contains("<base") {
            return named(images, in: [text])
        }
        return shown(images, in: text, at: url.deletingLastPathComponent(), root: root, isMoving: false)
    }

    /// Which of `images` `text`, a file's in `folder`, shows or may (`shown(_:in:at:root:isMoving:)` for the sought).
    static func shown(_ images: [URL], in text: String, at folder: URL, root: URL, isMoving: Bool) -> [URL] {
        shown(images.map(Sought.init), in: text, at: folder, root: root, isMoving: isMoving).map(\.url)
    }

    /// Which of `images` `text`, a file's in `folder`, shows or may. A link destination (`MarkdownReferences.candidates`)
    /// holding an image's name shows those it leads to, from the folder or the workspace's `root` (as an Obsidian vault
    /// reads one) or as an absolute path, and none when it leads to another file (each note's own `assets/image.png`).
    /// The rest of the text, destinations that lead nowhere left in it (one cut short, `image (1).png`), may show those
    /// whose names it holds (an embed by name, front matter, plain text), as no scan can be sure what those find (an
    /// Obsidian `![[photo.png]]` finds it anywhere). `isMoving` for the moving note's own text, whose links from its
    /// folder its rewrite follows, so only its other ways of naming one count.
    private static func shown(_ images: [Sought], in text: String, at folder: URL, root: URL, isMoving: Bool) -> [Sought] {
        var found: [Sought] = []
        var rest = ""
        var cursor = text.startIndex
        for candidate in MarkdownReferences.candidates(in: text).sorted(by: { $0.range.lowerBound < $1.range.lowerBound })
        where candidate.range.lowerBound >= cursor {
            let destination = candidate.destination
            // One holding no image's name leads to none of them: a symbolic link of another name has its own check.
            let mentioned = named(images, in: [destination, destination.removingPercentEncoding ?? destination])
            guard !mentioned.isEmpty else {
                continue
            }
            let places = isMoving ? places(of: destination, from: [folder], absolute: false) : []
            let isFollowed = mentioned.contains { $0.node.map(places.contains) == true }
            if !isFollowed {
                let led = Self.places(of: destination, from: [folder, root])
                // Leading nowhere, it may find one by its name (as Obsidian does), decoded (`Q%26A.png`).
                guard !led.isEmpty else {
                    found += mentioned
                    continue
                }
                found += mentioned.filter { $0.node.map(led.contains) == true }
            }
            rest += text[cursor..<candidate.range.lowerBound] + " "
            cursor = candidate.range.upperBound
        }
        rest += text[cursor...]
        found += named(images, in: [rest])
        return found
    }

    /// The files `destination` may lead to: from each of `folders`, or, `absolute`, as an absolute path, a `file:` URL,
    /// or a path from the home folder.
    private static func places(of destination: String, from folders: [URL], absolute: Bool = true) -> Set<FileNode> {
        var urls = folders.compactMap { localFile(destination, in: $0) }
        let path = splitPath(destination.trimmingCharacters(in: .whitespaces)).path
        let decoded = path.removingPercentEncoding ?? path
        guard absolute else {
            return Set(urls.compactMap(FileNode.init(of:)))
        }
        if path.hasPrefix("/") {
            urls.append(URL(fileURLWithPath: decoded))
        } else if path.hasPrefix("~/") {
            urls.append(URL(fileURLWithPath: NSString(string: decoded).expandingTildeInPath))
        } else if path.lowercased().hasPrefix("file:"), let url = URL(string: path), url.isFileURL {
            urls.append(url)
        }
        return Set(urls.compactMap(FileNode.init(of:)))
    }

    /// Which of `images` one of `texts` names: as written or with its character references read (`Q&amp;A.png` in a
    /// tag), in any case or composition, as written or percent-encoded.
    private static func named(_ images: [Sought], in texts: [String]) -> [Sought] {
        let folded = texts.flatMap { [$0, HTMLEntities.decode(Substring($0))] }.map(LinkFollower.folded)
        return images.filter { image in image.spellings.contains { spelling in folded.contains { $0.contains(spelling) } } }
    }

    /// Every string in `object`, a JSON value, and in what it holds.
    private static func strings(in object: Any) -> [String] {
        switch object {
        case let string as String:
            [string]
        case let array as [Any]:
            array.flatMap(strings(in:))
        case let dictionary as [String: Any]:
            dictionary.keys.map { $0 } + dictionary.values.flatMap(strings(in:))
        default:
            []
        }
    }

    /// `name` folded as a text holds it (`LinkFollower.folded`): as written, and percent-encoded as Markneat and as a URL
    /// path write it.
    static func spellings(of name: String) -> Set<String> {
        var spellings: Set<String> = [LinkFollower.folded(name), LinkFollower.folded(encoded(name))]
        if let path = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            spellings.insert(LinkFollower.folded(path))
        }
        return spellings
    }
}
