import MarkneatEditorCore
import UIKit

/// Writing Tools' looks over the text as it animates it, drawn by `drawContent(in:)`: UIKit's layout manager has no
/// temporary attributes, and colors set in the storage would be the block's text. Dimmed text draws as it is: UIKit's
/// Writing Tools never dims.
extension TextBlockUIView {
    func setAnimationLook(_ look: AnimationLook?, in range: NSRange) {
        var kept: [(NSRange, AnimationLook)] = []
        for (run, old) in animationLooks {
            let overlap = NSIntersectionRange(run, range)
            guard overlap.length > 0 else {
                kept.append((run, old))
                continue
            }
            if run.location < range.location {
                kept.append((NSRange(location: run.location, length: range.location - run.location), old))
            }
            if NSMaxRange(run) > NSMaxRange(range) {
                kept.append((NSRange(location: NSMaxRange(range), length: NSMaxRange(run) - NSMaxRange(range)), old))
            }
        }
        if let look, range.length > 0 {
            kept.append((range, look))
        }
        animationLooks = kept
    }

    /// `glyphs` cut into runs by the look each has, in order.
    func lookRuns(in glyphs: NSRange) -> [(NSRange, AnimationLook?)] {
        var runs: [(NSRange, AnimationLook?)] = []
        var location = glyphs.location
        let looks = animationLooks.map { (layoutManager.glyphRange(forCharacterRange: $0.0, actualCharacterRange: nil), $0.1) }
        for (range, look) in looks.sorted(by: { $0.0.location < $1.0.location }) {
            let run = NSIntersectionRange(range, glyphs)
            guard run.length > 0, run.location >= location else {
                continue
            }
            if run.location > location {
                runs.append((NSRange(location: location, length: run.location - location), nil))
            }
            runs.append((run, look))
            location = NSMaxRange(run)
        }
        if location < NSMaxRange(glyphs) {
            runs.append((NSRange(location: location, length: NSMaxRange(glyphs) - location), nil))
        }
        return runs
    }
}
