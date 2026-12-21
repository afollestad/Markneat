import MarkneatKit

/// Format and Insert in source mode: each command is a `SourceCommands` edit of the Markdown, applied as one undo step.
extension SourceTextHosting {
    /// Lands a composition, then applies the command, or beeps when it can't act.
    package func run(_ command: FormatCommand) {
        if command == .insert(.image) {
            chooseImagesToInsert()
            return
        }
        if command == .insert(.sketch) {
            drawSketchToInsert()
            return
        }
        commitComposition()
        guard isEditable, let (text, states) = lineStates(),
              let edit = command.edit(in: text, selection: sourceSelection, states: states) else {
            beep()
            return
        }
        apply(edit, named: command.name)
    }

    /// Whether the command can act now. Reads the lines it needs within `EditorLimits.validatedLength`, and says yes
    /// past one too long: the command beeps if it can't act.
    package func canRun(_ command: FormatCommand) -> Bool {
        guard isEditable, command != .insert(.image) || canChooseImages, command != .insert(.sketch) || canDrawSketch,
              let (text, states) = lineStates() else {
            return false
        }
        let selection = sourceSelection
        // Front matter is read within its first 16 KB (`MarkdownDocument.headerLengthLimit`): a line starting there and
        // longer than `validatedLength` runs across its end.
        guard SourceCommandBounds.linesAreShortEnoughToValidate(around: selection, reading: command.readsLines, in: text),
              !command.readsHeader || SourceCommandBounds.lineStart(at: min(EditorLimits.validatedLength, text.length) - 1, in: text) != nil else {
            return true
        }
        return command.canAct(in: text, selection: selection, states: states)
    }

    /// Applies `edit` as one undo step called `name`, kept apart from the typing before and after it, and selects what it
    /// says.
    package func apply(_ edit: SourceEdit, named name: String) {
        // A selection alone (a link's address): there's nothing to undo, and Undo would take the name.
        if !edit.changes.isEmpty {
            guard replace(edit.changes, named: name) else {
                beep()
                return
            }
        }
        reveal(edit.selection)
    }

    /// The text as it is now, and the states its lines start in, as the commands read them.
    package func lineStates() -> (NSString, SourceLineStates)? {
        guard let highlighter, let storage = sourceStorage else {
            return nil
        }
        let text = storage.string as NSString
        return (text, { highlighter.state(at: $0, in: text) })
    }

    /// Revealing a long selection lays all of it out, seconds over a large file: one the screen still overlaps after
    /// the edit stays put, and another shows its start.
    private func reveal(_ range: Range<Int>) {
        let selection = NSRange(location: range.lowerBound, length: range.count)
        selectSource(selection)
        if selection.length <= SourceCommandBounds.revealedLength {
            scrollRangeToVisible(selection)
        } else if NSIntersectionRange(shownCharacters() ?? NSRange(), selection).length == 0 {
            scrollRangeToVisible(NSRange(location: selection.location, length: 0))
        }
    }
}

/// How far the commands' checks read, so a menu asking as it opens never stalls on a large file.
private enum SourceCommandBounds {
    static let revealedLength = 16_384

    /// Whether the lines the checks read stay within `EditorLimits.validatedLength`: the selection's first and last (and
    /// the one before a selection's end at a line start), the file's first, and `reading` lines above and below the
    /// selection. The checks copy a line to read it.
    static func linesAreShortEnoughToValidate(
        around selection: NSRange, reading lines: (previous: Int, next: Int), in text: NSString
    ) -> Bool {
        let end = NSMaxRange(selection)
        guard let first = lineStart(at: selection.location, in: text), lineStart(at: end, in: text) != nil,
              selection.length == 0 || lineStart(at: end - 1, in: text) != nil, lineStart(at: 0, in: text) != nil else {
            return false
        }
        var start = first
        for _ in 0..<lines.previous where start > 0 {
            guard let previous = lineStart(at: start - 1, in: text) else {
                return false
            }
            start = previous
        }
        var next = end
        for _ in 0..<lines.next {
            // The line holding `next` is already known short, so its break is within the limit.
            let rest = NSRange(location: next, length: min(text.length - next, EditorLimits.validatedLength))
            let ending = text.rangeOfCharacter(from: lineBreaks, range: rest)
            guard ending.location != NSNotFound else {
                break
            }
            next = NSMaxRange(ending)
            if text.character(at: ending.location) == 0x0D, next < text.length, text.character(at: next) == 0x0A {
                next += 1
            }
            guard lineStart(at: next, in: text) != nil else {
                return false
            }
        }
        return true
    }

    /// Where the line holding `location` starts, found looking no further than `EditorLimits.validatedLength` either way
    /// for its ends; nil when it's longer.
    static func lineStart(at location: Int, in text: NSString) -> Int? {
        let limit = EditorLimits.validatedLength
        var location = min(max(location, 0), text.length)
        // A CRLF's LF belongs to the line its CR ends.
        if location > 0, location < text.length, text.character(at: location) == 0x0A, text.character(at: location - 1) == 0x0D {
            location -= 1
        }
        let before = NSRange(location: max(location - limit, 0), length: min(location, limit))
        let after = NSRange(location: location, length: min(text.length - location, limit))
        let start = text.rangeOfCharacter(from: lineBreaks, options: .backwards, range: before)
        let ending = text.rangeOfCharacter(from: lineBreaks, range: after)
        guard let lineStart = start.location != NSNotFound ? NSMaxRange(start) : before.location == 0 ? 0 : nil,
              let contentEnd = ending.location != NSNotFound ? ending.location : NSMaxRange(after) == text.length ? text.length : nil,
              contentEnd - lineStart <= limit else {
            return nil
        }
        return lineStart
    }

    /// What `NSString` ends a line at, as the commands split lines: `CharacterSet.newlines` has form and line tabulation too.
    private static let lineBreaks = CharacterSet(charactersIn: "\n\r\u{85}\u{2028}\u{2029}")
}
