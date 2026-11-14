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

    let item: URL
    let destination: URL
    let isFolder: Bool
    let request: AssetAwareMover.Request
    /// Images a single Markdown file carries, by where they are now, to where they land.
    private var carried: [URL: URL] = [:]
    /// Images from outside what moves that a transfer into another workspace copies beside a document.
    private var outsideCopies: [Placement: URL] = [:]
    /// Landing places that already hold the same image, which nothing is copied over.
    private var reused: Set<URL> = []
    private var planned: Set<String> = []
    private var created: [URL] = []
    /// Outside copies that failed after a folder went, whose references stay as written.
    private var failedCopies: Set<URL> = []
    private var failedDocuments: Set<URL> = []

    init(item: URL, destination: URL, isFolder: Bool, request: AssetAwareMover.Request) {
        self.item = item
        self.destination = destination
        self.isFolder = isFolder
        self.request = request
    }

    /// Plans where `document`'s images go. A single file carries only images really inside its folder: one reached
    /// through a symbolic link to somewhere else is referenced where it is.
    mutating func add(_ document: TravellingDocument) {
        for source in document.imageSources.sorted() {
            guard let image = AssetAwareMover.localFile(source, in: document.originDirectory), HTMLExporter.isCopyableImage(image) else {
                continue
            }
            if isFolder, AssetAwareMover.isInside(image, item) {
                continue
            }
            if !isFolder, AssetAwareMover.isReallyInside(image, document.originDirectory) {
                guard carried[image] == nil else {
                    continue
                }
                let path = AssetAwareMover.relativePath(of: image, from: document.originDirectory)
                carried[image] = landingPlace(for: image, at: document.landingDirectory.appendingPathComponent(path))
            } else if request.crossesWorkspaces {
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

    /// Copies a file's images, then moves or copies the item; a folder goes first, since its images land inside it. If
    /// a file's images or the item fail, the copies made so far are removed; an image a folder's file needs from
    /// outside that fails to copy leaves that file's reference to it as written.
    mutating func copyImagesAndTransferItem() throws {
        let copies = carried.map { ($0.key, $0.value) } + outsideCopies.map { ($0.key.image, $0.value) }
        do {
            if !isFolder {
                for (image, landing) in copies where !reused.contains(landing) {
                    try copy(image, to: landing)
                }
            }
            switch request.mode {
            case .move:
                try CoordinatedFiles.move(item, to: destination)
            case .copy:
                try CoordinatedFiles.copy(item, to: destination)
            }
        } catch {
            Self.removeCreated(created)
            throw error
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

    /// Rewrites the landed `document`'s destinations; returns whether every one that changed was rewritten.
    mutating func rewrite(_ document: TravellingDocument) -> Bool {
        let rewrite = MarkdownReferences.rewrite(document.source, parsed: document.parsed) { transformed($0, in: document) }
        let missedCopy = document.imageSources.contains { source in
            guard let image = AssetAwareMover.localFile(source, in: document.originDirectory),
                  let copy = outsideCopies[Placement(image: image, directory: document.landingDirectory)] else {
                return false
            }
            return failedCopies.contains(copy)
        }
        let isComplete = rewrite.skipped.isEmpty && !missedCopy
        if rewrite.isChanged {
            // Never through a symbolic link, which would change the file it leads to; a folder's links never travel
            // as documents, so this only holds the line.
            guard (try? document.landing.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else {
                failedDocuments.insert(document.landing)
                return false
            }
            // Written only over what was read: anyone who changed the file meanwhile keeps their change.
            guard let landed = try? MarkdownFileStore.read(document.landing), landed.source.bytes == document.source else {
                failedDocuments.insert(document.landing)
                return false
            }
            let expectation = landed.stamp.map { WriteExpectation.stamp($0) } ?? .anything
            let written = try? MarkdownFileStore.write(rewrite.bytes, encoding: document.encoding, to: document.landing, expecting: expectation)
            guard written != nil else {
                failedDocuments.insert(document.landing)
                return false
            }
        }
        if !isComplete {
            failedDocuments.insert(document.landing)
        }
        return isComplete
    }

    /// What `destination`, written in `document`, becomes once it lands; `nil` when it stays as written.
    private func transformed(_ destination: String, in document: TravellingDocument) -> String? {
        guard let file = AssetAwareMover.localFile(destination, in: document.originDirectory) else {
            return nil
        }
        let target: URL
        if let landing = carried[file] {
            target = landing
        } else if isFolder, file.path == item.path {
            // A link to the moved folder itself, through its old name, needs its new one.
            target = self.destination
        } else if isFolder, AssetAwareMover.isInside(file, item) {
            // Inside a moved folder, a path that climbs out of it and back in through its old name needs its new one.
            target = self.destination.appendingPathComponent(AssetAwareMover.relativePath(of: file, from: item))
        } else if file.path == document.origin.standardizedFileURL.path {
            target = document.landing
        } else if let copy = outsideCopies[Placement(image: file, directory: document.landingDirectory)] {
            guard !failedCopies.contains(copy) else {
                return nil
            }
            target = copy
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
        return AssetAwareMover.encoded(AssetAwareMover.relativePath(of: target, from: document.landingDirectory)) + suffix
    }

    /// `preferred`, or, when a different file already holds it, the first free `name-2.png`-style name beside it. A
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
                if !FileManager.default.fileExists(atPath: candidate.path) {
                    break
                }
                if candidate.canonicalFilePath == image.canonicalFilePath
                    || FileManager.default.contentsEqual(atPath: candidate.path, andPath: image.resolvingSymlinksInPath().path) {
                    reused.insert(candidate)
                    break
                }
            }
            candidate = folder.appendingPathComponent("\(stem)-\(counter)\(pathExtension)")
            counter += 1
        }
        planned.insert(candidate.standardizedFileURL.path.lowercased())
        return candidate
    }

    /// Removes what a failed transfer made, newest first: its image copies, and its folders only once they're empty,
    /// so a file something else put in one meanwhile (an image pasted there, another window's transfer) stays.
    static func removeCreated(_ created: [URL]) {
        for url in created.reversed() {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                if (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                    try? FileManager.default.removeItem(at: url)
                }
            } else {
                // Coordinated, as every delete in a workspace is: another app may already be presenting the copy.
                try? CoordinatedFiles.delete(url) { try FileManager.default.removeItem(at: $0) }
            }
        }
    }

    /// Copies `image` to `landing`, making the folders it needs; records what it made, so a failure can remove it.
    private mutating func copy(_ image: URL, to landing: URL) throws {
        var missing: [URL] = []
        var current = landing.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: current.path) {
            missing.append(current)
            current = current.deletingLastPathComponent()
        }
        for folder in missing.reversed() {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            created.append(folder)
        }
        try CoordinatedFiles.copy(image.resolvingSymlinksInPath(), to: landing)
        created.append(landing)
    }
}
