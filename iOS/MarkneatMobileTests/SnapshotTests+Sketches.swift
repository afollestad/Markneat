import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import Observation
import PencilKit
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    @Test func aSketchsBadgeReopensItOnlyAsTheFingerLiftsOnIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        let opened = OpenedSketches()
        editor.controller.drawSketch = { editing, _ in
            opened.files.append(editing)
            return nil
        }
        editor.show("Some ![s](s.png) and ![t](t.png)\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        let store = ImageStore()
        view.engine.imageStore = store
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        _ = try Self.loadSketch("s.png", reaching: 100, in: view, store: store, folder: folder)
        let second = try Self.loadSketch("t.png", reaching: 60, in: view, store: store, folder: folder)
        let reach = view.handleFilter.reach
        func badge(at offset: Int) throws -> (target: ImageResizeTarget, rect: CGRect) {
            let block = try #require(view.engine.mounted.values.first { $0.leaf == 0 }).view
            let before = view.engine.caretRect(in: block, at: offset)
            let after = view.engine.caretRect(in: block, at: offset + 1)
            view.tappedImage(at: CGPoint(x: (before.minX + after.minX) / 2, y: after.maxY - 20))
            let target = try #require(view.canvas.imageTarget)
            return (target, try #require(target.badgeRect))
        }

        // Lifted off the first's badge, or taken away, it stays shut.
        let first = try badge(at: 5)
        let center = CGPoint(x: first.rect.midX, y: first.rect.midY)
        view.sketchBadgePress = view.sketchBadge(at: center, among: [first.target], reach: reach)
        view.endSketchBadgePress(at: CGPoint(x: first.rect.minX - reach - 1, y: center.y), reach: reach)
        view.sketchBadgePress = view.sketchBadge(at: center, among: [first.target], reach: reach)
        view.endSketchBadgePress(at: nil, reach: reach)
        #expect(view.sketchBadgePress == nil)

        let other = try badge(at: 11)
        let nearEdge = CGPoint(x: other.rect.minX - reach + 1, y: other.rect.midY)
        let edge = try #require(view.sketchBadge(at: nearEdge, among: [other.target], reach: reach))
        view.sketchBadgePress = edge
        view.endSketchBadgePress(at: CGPoint(x: other.rect.midX, y: other.rect.midY), reach: reach)
        try await waitUntil { !opened.files.isEmpty }
        #expect(opened.files.map { $0?.png } == [second])
    }

    /// Blank: a snapshot catches none of PencilKit's ink.
    @Test(arguments: [ColorScheme.light, .dark])
    func sketchScreen(colorScheme: ColorScheme) throws {
        try assertMobileSnapshot(SketchScreenHost().ignoresSafeArea(), named: colorScheme == .dark ? "dark" : nil, colorScheme: colorScheme)
    }

    /// As a relock ends it, with PencilKit's color picker perhaps still up.
    @Test func endingASketchTakesDownWhatStandsOverIt() async throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.finish = { _ in }
        root.present(UINavigationController(rootViewController: screen), animated: false)
        try await poll { screen.viewIfLoaded?.window != nil }
        let over = UIViewController()
        screen.present(over, animated: false)
        try await poll { over.viewIfLoaded?.window != nil }

        screen.end(done: true, animated: false)

        try await poll { root.presentedViewController == nil }
    }

    /// A sketch named `name`, its stroke reaching `reaching` across, beside the document in `folder`, loaded as the list
    /// would; its bytes.
    private static func loadSketch(_ name: String, reaching: CGFloat, in view: BlockListUIView, store: ImageStore, folder: URL) throws -> Data {
        let sketch = Sketch(
            drawing: PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: reaching, y: 100))]),
            canvasSize: CGSize(width: 150, height: 120)
        )
        let png = try #require(sketch.png())
        let url = folder.appendingPathComponent(name)
        // As `loadImage(in:folder:)` does: the blocks are loading it already.
        try png.write(to: url, options: .atomic)
        let key = ImageReference.file(url.standardizedFileURL).key
        store.finish(key, ImageDecoder.decode(png), sketch: SketchChunk.contains(png))
        view.engine.imageDidLoad(key: key)
        view.engine.layOutLoadedImages()
        view.layoutIfNeeded()
        return png
    }
}

@MainActor
@Observable
private final class OpenedSketches {
    var files: [SketchFile?] = []
}

private struct SketchScreenHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: SketchScreen(editing: nil, width: 320, ink: .black))
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}
