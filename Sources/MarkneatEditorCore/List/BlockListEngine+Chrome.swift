import MarkneatKit

/// What the canvas draws beside the mounted blocks (`BlockChrome`): quote bars, list markers, and task boxes.
extension BlockListEngine {
    /// One bar per run of a quote's blocks: each block's piece meets the next one's, and drawn apart, their rounded ends
    /// would notch the bar at every gap.
    package static func joiningQuoteBars(_ chrome: [BlockChrome]) -> [BlockChrome] {
        var bars: [CGRect] = []
        var others: [BlockChrome] = []
        for item in chrome {
            if case .quoteBar(let rect) = item {
                bars.append(rect)
            } else {
                others.append(item)
            }
        }
        bars.sort { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        var joined: [CGRect] = []
        for bar in bars {
            if let last = joined.last, last.minX == bar.minX, bar.minY <= last.maxY + 0.5 {
                joined[joined.count - 1] = last.union(bar)
            } else {
                joined.append(bar)
            }
        }
        return joined.map(BlockChrome.quoteBar) + others
    }

    package func chrome(for block: MountedBlock, slotTop: CGFloat, frame: CGRect, geometry: ColumnGeometry) -> [BlockChrome] {
        var result: [BlockChrome] = []
        var edge = geometry.leading
        var listDepth = 0
        for (depth, frameKind) in block.containers.frames.enumerated() {
            switch frameKind {
            case .quote:
                let barX = edge + (theme.pointsPerEm * EditorMetrics.quoteBarInset).rounded()
                let barTop = block.continues[depth] ? slotTop : frame.minY
                let width = max((theme.pointsPerEm * EditorMetrics.quoteBarWidth).rounded(), 2)
                result.append(.quoteBar(CGRect(x: barX, y: barTop, width: width, height: frame.maxY - barTop)))
                edge += (theme.pointsPerEm * EditorMetrics.quoteIndent).rounded()
            case .listItem(let item):
                edge += (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
                if block.opens[depth] {
                    let trailing = edge - (theme.pointsPerEm * EditorMetrics.markerGap).rounded()
                    let baseline = frame.minY + markerBaseline(in: block.view)
                    if let checked = item.task {
                        let box = checkboxRect(trailing: trailing, baseline: baseline)
                        result.append(.checkbox(box, checked: checked, leaf: block.leaf, depth: depth))
                    } else {
                        let number = item.marker.isOrdered ? displayNumber(of: item, atDepth: depth, leaf: block.leaf) : nil
                        let marker = BlockRenderer.marker(for: item, depth: listDepth, number: number)
                        result.append(.marker(marker, trailing: trailing, baseline: baseline))
                    }
                }
                listDepth += 1
            }
        }
        return result
    }

    /// The baseline of `view`'s first line, in the view, lifting a line of attachments alone by its first cell's offset.
    private func markerBaseline(in view: BlockTextHosting) -> CGFloat {
        if let text = firstTextBaseline(in: view) {
            return text.baseline
        }
        guard let storage = view.blockStorage, storage.length > 0,
              let cell = AttachmentCell.of(storage.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment) else {
            return view.firstBaseline
        }
        return view.firstBaseline + cell.cellBaselineOffset().y
    }

    /// The baseline of the first character on `view`'s first line that's neither an attachment nor a line end, in the
    /// view, and that character's font. TextKit puts an attachment's location at its cell's bottom, which a placeholder
    /// drops below the baseline and a footnote marker lifts off it, and a line end's at its fragment's.
    func firstTextBaseline(in view: BlockTextHosting) -> (baseline: CGFloat, font: PlatformFont)? {
        guard let layoutManager = view.blockLayoutManager, let storage = view.blockStorage,
              layoutManager.numberOfGlyphs > 0, storage.length > 0 else {
            return nil
        }
        var glyphs = NSRange()
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &glyphs)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let text = storage.string as NSString
        let first = (characters.location..<NSMaxRange(characters)).first { index in
            storage.attribute(.attachment, at: index, effectiveRange: nil) == nil
                && !(Unicode.Scalar(text.character(at: index)).map(CharacterSet.newlines.contains) ?? false)
        }
        guard let first else {
            return nil
        }
        let font = storage.attribute(.font, at: first, effectiveRange: nil) as? PlatformFont ?? theme.bodyFont
        let glyph = layoutManager.glyphIndexForCharacter(at: first)
        return (view.textOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: glyph).y, font)
    }

    /// A task box ending at `trailing`, centered on the body text's x-height above `baseline`.
    private func checkboxRect(trailing: CGFloat, baseline: CGFloat) -> CGRect {
        let size = (theme.pointsPerEm * EditorMetrics.checkboxSize).rounded()
        let center = baseline - theme.bodyFont.xHeight / 2
        return CGRect(x: trailing - size, y: (center - size / 2).rounded(), width: size, height: size)
    }

    /// How far a leaf's containers indent it, in points.
    package func indent(of containers: ContainerPath) -> CGFloat {
        containers.frames.reduce(0) { total, frame in
            switch frame {
            case .quote:
                total + (theme.pointsPerEm * EditorMetrics.quoteIndent).rounded()
            case .listItem:
                total + (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
            }
        }
    }

    package func continuation(of leaf: Leaf, segment: Int, after previous: Leaf?) -> [Bool] {
        leaf.containers.frames.indices.map { depth in
            segment > 0 || previous.map { depth < $0.containers.depth && $0.containers.frames[depth].id == leaf.containers.frames[depth].id } == true
        }
    }

    package func openings(of leaf: Leaf, segment: Int, after previous: Leaf?) -> [Bool] {
        let continues = continuation(of: leaf, segment: segment, after: previous)
        return continues.map { !$0 }
    }
}
