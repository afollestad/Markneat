import MarkneatKit

/// Lays out a block's rendered text: it asks `BlockLineBreaks` where lines may break, and keeps a balanced block's planned
/// breaks in step with edits to its text. Open for the Mac view's, which finds points in a table row's cells.
nonisolated open class BlockTextLayoutManager: NSLayoutManager {
    /// Where the lines of a block whose lines are balanced (`RenderedBlock.balancesLines`) may break.
    package var lineBreaks: LineBreakPlan?
    /// The width `lineBreaks` were planned at, even where there were none to plan.
    package var plannedWidth: CGFloat?

    override public init() {
        super.init()
        delegate = BlockLineBreaks.shared
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Plans an edited text's breaks before TextKit lays the edited lines out again, so typing lays them out once.
    override public func processEditing(
        for textStorage: NSTextStorage,
        edited editMask: PlatformEditActions,
        range newCharRange: NSRange,
        changeInLength delta: Int,
        invalidatedRange invalidatedCharRange: NSRange
    ) {
        var invalidated = invalidatedCharRange
        if editMask.contains(.editedCharacters), newCharRange.location == 0, newCharRange.length == textStorage.length {
            // Text replaced whole is a block shown afresh, planned as it's laid out at the width it shows at.
            lineBreaks = nil
            plannedWidth = nil
        } else if editMask.contains(.editedCharacters), let width = plannedWidth {
            // Text left to TextKit's wrapping stays so while edited: planning it then would move every line above the edit.
            if let plan = lineBreaks {
                let replanned = LineBreakPlanner.replanning(plan, width: width, edited: newCharRange, changeInLength: delta, in: textStorage)
                lineBreaks = replanned
                // TextKit lays lines out again from the edit on, so from wherever above it they now break otherwise too.
                let from = Self.firstChangedLine(from: plan, to: replanned, edited: newCharRange, changeInLength: delta)
                invalidated = NSUnionRange(invalidated, NSRange(location: from, length: textStorage.length - from))
            }
            LineBreakPlanner.keep(lineBreaks, for: textStorage, width: width)
        }
        super.processEditing(
            for: textStorage,
            edited: editMask,
            range: newCharRange,
            changeInLength: delta,
            invalidatedRange: invalidated
        )
    }

    /// Where the first line above an edit at `edited` whose breaks `plan` and `replanned` disagree on starts; the edit's
    /// own place where they agree.
    private static func firstChangedLine(from plan: LineBreakPlan, to replanned: LineBreakPlan?, edited: NSRange, changeInLength delta: Int) -> Int {
        let moved = plan.balancedFrom > edited.location ? plan.balancedFrom + delta : plan.balancedFrom
        guard let replanned, replanned.balancedFrom == moved else {
            return min(edited.location, plan.balancedFrom, replanned?.balancedFrom ?? plan.balancedFrom)
        }
        var line = plan.balancedFrom
        for (index, old) in plan.breaks.enumerated() where old < edited.location {
            if index >= replanned.breaks.count || replanned.breaks[index] != old {
                return line
            }
            line = old
        }
        return edited.location
    }
}
