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

    /// Opens the canvas on a new sketch as wide as the caret's block's text, and puts it in there, if the view still
    /// shows the file.
    package func drawSketchToInsert() {
        guard canDrawSketch, let controller, let draw = controller.drawSketch, let document, let target = pasteTarget(in: document) else {
            host.beep()
            return
        }
        let width = min(textWidth(ofLeafAt: target.start), SketchChunk.maxCanvasSide)
        Task { [weak self, weak controller] in
            guard let sketch = await draw(nil, width), let self, let controller, shows(controller) else {
                return
            }
            insert([.sketch(sketch.png, size: sketch.size)], named: "Insert Sketch")
        }
    }

    /// Reopens the sketch `target` shows on the canvas. What comes back goes in a new file, the old one kept for undo to
    /// point back at; with the image gone by then, it goes in at the caret instead, rather than be lost. Beeps for an
    /// image with no strokes in it.
    package func editSketch(_ target: ImageResizeTarget) {
        guard isEditable, let controller, let draw = controller.drawSketch, let directory = imageDirectory,
              case .file(let url)? = ImageReference(source: target.source, relativeTo: directory) else {
            host.beep()
            return
        }
        // The host too, which the engine holds unowned (`insert(_:held:named:)`).
        Task { [weak self, weak controller, weak host] in
            // Off the main actor: a file a cloud provider evicted downloads.
            let png = await ImageReads.onReads { ImageReads.readFile(url) }
            guard let self, let controller, let host, shows(controller) else {
                return
            }
            guard let png, let payload = SketchChunk.payload(in: png) else {
                host.beep()
                return
            }
            guard let edited = await draw(SketchFile(png: png, size: payload.canvasSize), payload.canvasSize.width),
                  shows(controller), imageDirectory == directory else {
                return
            }
            let sketch = ImageImport.sketch(edited.png, size: edited.size)
            let brought = await ImageIntake.bringIn([sketch], into: directory, claim: controller.assetClaim?(), progress: CopyProgress())
            guard let image = brought?.first else {
                host.beep()
                return
            }
            // As `place` does.
            if let reference = ImageReference(source: image.spec.source, relativeTo: directory) {
                imageStore.forget(reference.key)
            }
            guard shows(controller), imageDirectory == directory else {
                AssetImporter.discard([image.imported])
                return
            }
            var refused = false
            replace(target, with: image.spec.source, size: edited.size) { refused = true }
            guard refused else {
                return
            }
            // Only when refused, as `place` takes its images back.
            AssetImporter.discard([image.imported])
            insert([sketch], named: "Insert Sketch")
        }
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
