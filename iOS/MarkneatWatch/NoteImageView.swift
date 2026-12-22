import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// A note's image, decoded no wider than the screen, or its alt text where it can't show.
struct NoteImageView: View {
    let image: ReadingImage
    let note: NoteEditor?
    let follow: (String) -> Void
    @Environment(\.displayScale) private var scale
    /// Kept as its row scrolls away and back, which cancels and restarts the task.
    @State private var loaded: Loaded?

    var body: some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                if let link = image.link {
                    follow(link)
                }
            }
            .accessibilityAddTraits(image.link == nil ? [] : .isLink)
            .task(id: Reading(key: key, keyChanges: note?.keyChanges ?? 0)) {
                // One that may load later tries again as its row comes back; the rest stay.
                guard let note, loaded.map({ $0.key != key || $0.mayLoad(after: note.keyChanges) }) ?? true else {
                    return
                }
                let keyChanges = note.keyChanges
                let load = await note.load(image, width: Int(Self.width * scale))
                // Cancelled as its row scrolled away, a web read comes back unreachable, not unreadable.
                guard !Task.isCancelled else {
                    return
                }
                loaded = Loaded(key: key, keyChanges: keyChanges, load: load)
            }
    }

    /// A 46mm watch's screen, which no image needs more of.
    private static let width = 208.0

    /// A block keeps its view as a reload puts another image in its place.
    private var key: LoadKey {
        LoadKey(source: image.source, allowsRemote: note.map { $0.isRemote(image) && $0.allowsRemoteImages } ?? false)
    }

    @ViewBuilder
    private var content: some View {
        switch loaded.flatMap({ $0.key == key ? $0.load : nil }) {
        case .loaded(let decoded, let isSketch, _):
            LoadedImage(image: decoded, alt: image.alt, isSketch: isSketch)
        case .blocked:
            alt(systemImage: "network")
        case .unavailable, .unreadable:
            alt(systemImage: "photo")
        case nil:
            ProgressView()
                .frame(maxWidth: .infinity)
        }
    }

    private func alt(systemImage: String) -> some View {
        Label(image.alt.isEmpty ? "Image" : image.alt, systemImage: systemImage)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// A decoded image at its own size, or the screen's width if wider.
struct LoadedImage: View {
    let image: CGImage
    let alt: String
    /// A sketch's ink is drawn for a light page, so black ink would vanish on the watch's black without a backing.
    var isSketch = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Image(image, scale: scale, label: Text(alt))
            .resizable()
            .scaledToFit()
            .frame(maxWidth: CGFloat(image.width) / scale)
            .panelBackground(isSketch)
    }
}

private struct LoadKey: Hashable {
    let source: String
    let allowsRemote: Bool
}

private struct Reading: Hashable {
    let key: LoadKey
    let keyChanges: Int
}

private struct Loaded {
    let key: LoadKey
    let keyChanges: Int
    let load: NoteEditor.ImageLoad

    func mayLoad(after keyChanges: Int) -> Bool {
        switch load {
        case .unavailable: true
        case .unreadable, .loaded(_, _, isLocked: true): keyChanges != self.keyChanges
        case .loaded, .blocked: false
        }
    }
}
