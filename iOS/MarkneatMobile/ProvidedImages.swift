import Foundation
import MarkneatEditorCore
import UniformTypeIdentifiers

/// Images other apps hand over (a drop, the photo picker), copied into a folder of their own in the temporary folder as
/// they're given: a provider's file goes once it has handed it over, and a drop's providers give theirs only to a load
/// started while the drop is performed, so the copies start as this is made.
struct ProvidedImages {
    /// Where images are copied before they're brought in.
    static let copies = FileManager.default.temporaryDirectory.appending(path: "Images", directoryHint: .isDirectory)

    /// Holds one numbered folder per image, each with its copy.
    let folder: URL
    private let count: Int
    /// One per copy being made; the panel the system shows over a slow drop cancels a drop's.
    let progress: [Progress]
    private let loads = DispatchGroup()

    init(_ providers: [NSItemProvider]) {
        folder = Self.copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
        count = providers.count
        var progress: [Progress] = []
        for (index, provider) in providers.enumerated() {
            let types = provider.registeredContentTypes.filter { $0.conforms(to: .image) }
            // A type other apps show, where it has one: few Markdown renderers show HEIC.
            guard let type = [UTType.png, .jpeg, .gif].first(where: types.contains) ?? types.first else {
                continue
            }
            loads.enter()
            progress.append(Self.copy(type, of: provider, into: folder.appendingPathComponent("\(index)", isDirectory: true), then: loads))
        }
        self.progress = progress
    }

    /// Off the main actor: the provider hands its file over on a queue of its own.
    private nonisolated static func copy(
        _ type: UTType, of provider: NSItemProvider, into slot: URL, then loads: DispatchGroup
    ) -> Progress {
        let named = provider.suggestedName?.replacingOccurrences(of: "/", with: "-")
        return provider.loadFileRepresentation(for: type) { url, _, _ in
            defer { loads.leave() }
            guard let url else {
                return
            }
            let name = named.map { name in
                let given = (name as NSString).pathExtension
                if UTType(filenameExtension: given)?.conforms(to: type) == true {
                    return name
                }
                // A photo named for its HEIC original arrives as the JPEG asked for.
                let base = UTType(filenameExtension: given)?.conforms(to: .image) == true ? (name as NSString).deletingPathExtension : name
                return "\(base).\(type.preferredFilenameExtension ?? url.pathExtension)"
            } ?? url.lastPathComponent
            try? FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: url, to: slot.appendingPathComponent(name))
        }
    }

    /// The copies, in the order they were given, once they're all made; none, with the folder gone, when one couldn't be.
    func chosen() async -> ChosenImages {
        await withCheckedContinuation { continuation in
            loads.notify(queue: .main) {
                continuation.resume()
            }
        }
        let files = (0..<count).compactMap { index in
            let slot = folder.appendingPathComponent("\(index)", isDirectory: true)
            return (try? FileManager.default.contentsOfDirectory(at: slot, includingPropertiesForKeys: nil))?.first
        }
        guard files.count == count, count > 0 else {
            try? FileManager.default.removeItem(at: folder)
            return ChosenImages(files: [], failed: progress.contains(where: \.isCancelled) ? 0 : count)
        }
        return ChosenImages(files: files, copies: folder)
    }

    /// `files`, a picker's own copies, moved into one folder, for them to go together. One that won't move stays.
    static func gathered(_ files: [URL]) -> ChosenImages {
        let folder = copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let gathered = files.enumerated().map { index, file in
            let slot = folder.appendingPathComponent("\(index)", isDirectory: true)
            let place = slot.appendingPathComponent(file.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file, to: place)
                return place
            } catch {
                return file
            }
        }
        return ChosenImages(files: gathered, copies: folder)
    }
}
