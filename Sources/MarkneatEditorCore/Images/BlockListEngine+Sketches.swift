import MarkneatKit

/// Sketches: the app's canvas (`EditorController.drawSketch`) draws one, which goes in as an image sized to its canvas
/// (`insert(_:held:named:)`), and reopens a sketch's image to edit it.
extension BlockListEngine {
    /// Whether Insert ▸ Sketch… can put a sketch where the caret is: where images go, but not in a table cell, which
    /// takes no size.
    package var canDrawSketch: Bool {
        guard takesImages, controller?.drawSketch != nil, let document, let target = pasteTarget(in: document) else {
            return false
        }
        return !Self.holdsCells(document.leaves[target.start.index].kind)
    }

    /// Opens the canvas on a new sketch as wide as the caret's block's text, and puts it in there, on the list showing
    /// the file once the canvas closes.
    package func drawSketchToInsert() {
        host.commitMarkedText()
        guard canDrawSketch, let controller, let draw = controller.drawSketch, let document, let target = pasteTarget(in: document) else {
            host.beep()
            return
        }
        let width = min(textWidth(ofLeafAt: target.start), SketchChunk.maxCanvasSide)
        let block = document.leaves[target.start.index].id
        controller.sketching = Task { [weak controller] in
            guard let sketch = await draw(nil, width), let engine = controller?.engine else {
                return
            }
            // No caret on a list built afresh while the canvas was out, nor on this one until UIKit gives the keyboard back.
            if let shown = engine.document, engine.pasteTarget(in: shown) == nil, engine.leafIndex(of: block) != nil {
                let start = shown.position(of: target.start, in: document)
                if target.start.index == target.end.index, target.start != target.end {
                    engine.select(from: start, to: max(start, shown.position(of: target.end, in: document, endingRange: true)), backward: false)
                } else {
                    engine.placeCaret(at: start)
                }
            }
            _ = await engine.insert([.sketch(sketch.png, size: sketch.size)], named: "Insert Sketch")?.value
        }
    }

    /// Reopens the sketch `target` shows on the canvas. What comes back goes in a new file, the old one kept for undo to
    /// point back at; with the image gone by then, it goes in at the caret instead, rather than be lost. Beeps for an
    /// image with no strokes in it.
    package func editSketch(_ target: ImageResizeTarget) {
        // A double-click on the badge, before the canvas's sheet takes the window: a second sheet would queue on the old
        // drawing, and its Done find the image gone and insert a copy.
        guard !editsSketch else {
            return
        }
        guard isEditable, let controller, let draw = controller.drawSketch, let directory = imageDirectory,
              case .file(let url)? = ImageReference(source: target.source, relativeTo: directory) else {
            host.beep()
            return
        }
        // So Undo reaches the edit, as after a resize.
        if !documentHasKeyboard {
            host.giveKeyboardToCanvas()
        }
        editsSketch = true
        let keys = imageStore.keys
        // The host too, which the engine holds unowned (`insert(_:held:named:)`).
        controller.sketching = Task { [weak self, weak controller, weak host] in
            defer {
                self?.editsSketch = false
            }
            // Off the main actor: a file a cloud provider evicted downloads.
            let original = await ImageReads.onReads { ImageReads.openFile(url, keys: keys) }
            guard let self, let controller, let host, shows(controller) else {
                return
            }
            guard let (png, key) = original, let payload = SketchChunk.payload(in: png) else {
                host.beep()
                return
            }
            guard let edited = await draw(SketchFile(png: png, size: payload.canvasSize), payload.canvasSize.width) else {
                return
            }
            await controller.engine?.place(.sketch(edited.png, size: edited.size, key: key), size: edited.size, over: target, in: directory)
        }
    }

    /// The edited `sketch` in a new file, `target` pointed at it. Called on the list showing the file once the canvas
    /// closes, which may not be the one that opened it: an iPad window crossing size classes builds the note's list afresh.
    private func place(_ sketch: ImageImport, size: CGSize, over target: ImageResizeTarget, in directory: URL) async {
        // The host held across the copy, as `insert(_:held:named:)` holds it.
        guard let controller, let host, imageDirectory == directory else {
            return
        }
        let brought = await ImageIntake.bringIn(
            [sketch], into: directory, claim: controller.assetClaim?(), key: controller.noteKey?(), progress: CopyProgress()
        )
        guard let image = brought?.first else {
            host.beep()
            return
        }
        // As `place(_:from:for:over:named:)` does.
        if let reference = ImageReference(source: image.spec.source, relativeTo: directory) {
            imageStore.forget(reference.key)
        }
        guard shows(controller), imageDirectory == directory else {
            AssetImporter.discard([image.imported])
            return
        }
        var refused = false
        replace(target, with: image.spec.source, size: size) { refused = true }
        guard refused else {
            return
        }
        // Only when refused, as `place(_:from:for:over:named:)` takes its images back.
        AssetImporter.discard([image.imported])
        _ = await insert([sketch], named: "Insert Sketch")?.value
    }

    /// The sketch under `point` (in the canvas) that Edit Sketch… reopens.
    package func sketch(at point: CGPoint) -> ImageResizeTarget? {
        resizableImage(at: point).flatMap { $0.isSketch ? $0 : nil }
    }

    /// VoiceOver's Edit Sketch actions, for the sketches in the caret's block or the one block selected.
    func sketchActions() -> [CaretAction] {
        guard isEditable, controller?.drawSketch != nil, let document,
              let leaf = (caretPosition() ?? selection?.focus)?.index ?? blockSelection.flatMap({ $0.anchor == $0.focus ? $0.anchor : nil }),
              let block = mounted.values.first(where: { $0.leaf == leaf }) else {
            return []
        }
        var sketches: [ImageResizeTarget] = []
        forEachImage(in: block, document) { target in
            if opensSketch(target.source) {
                var sketch = target
                sketch.isSketch = true
                sketches.append(sketch)
            }
            return false
        }
        return sketches.enumerated().map { number, target in
            CaretAction(name: sketches.count == 1 ? "Edit Sketch" : "Edit Sketch \(number + 1)") { [weak self] in
                self?.editSketch(target)
                return true
            }
        }
    }

    /// Whether the image `source` names is a sketch, loaded, that the app's canvas can reopen.
    func opensSketch(_ source: String) -> Bool {
        guard controller?.drawSketch != nil, let directory = imageDirectory,
              let reference = ImageReference(source: source, relativeTo: directory), case .file = reference else {
            return false
        }
        return imageStore.entry(for: reference.key)?.isSketch == true
    }

    /// Points the image `target` showed, in its block wherever that is now, at `source`, as one undo step; `refused` runs
    /// when the image isn't there, or the app refuses the edit.
    private func replace(_ target: ImageResizeTarget, with source: String, size: CGSize, refused: @escaping () -> Void) {
        host.commitMarkedText()
        guard isEditable, var trial = document, let leaf = leafIndex(of: target.block) else {
            refused()
            return
        }
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        reconcile([leaf], in: &trial)
        guard trial.replaceImage(target.source, inLeaf: leaf, with: source, width: width, height: height) else {
            refused()
            return
        }
        commitImageEdit(ofLeaf: leaf, named: "Edit Sketch", refused: refused) { document in
            reconcile([leaf], in: &document)
            document.replaceImage(target.source, inLeaf: leaf, with: source, width: width, height: height)
        }
    }

    /// How wide the text of the block showing `position` is laid out, or the column's width when it isn't mounted.
    private func textWidth(ofLeafAt position: DocumentPosition) -> CGFloat {
        guard let container = mounted[item(holding: position)]?.view.blockTextContainer else {
            return columnGeometry().width
        }
        return max(container.size.width - 2 * container.lineFragmentPadding, Self.minimumImageWidth)
    }
}
