import MarkneatKit

/// A Format or Insert command, as source mode takes it from either platform's menus and keys.
package enum FormatCommand: Hashable {
    case indent
    case outdent
    case moveUp
    case moveDown
    case toggle(InlineFormat)
    case style(BlockStyle)
    /// Link included: the link at the caret or selection, or a new one.
    case insert(InsertCommand)

    /// The undo step's name.
    var name: String {
        switch self {
        case .indent: "Indent"
        case .outdent: "Outdent"
        case .moveUp, .moveDown: "Move"
        case .toggle(let format): format.style.undoName
        case .style(let style): style.title
        case .insert(.link): "Link"
        case .insert(let command): command.title
        }
    }

    /// What the command makes of `text`, or nil when it can't act. Images and sketches are the host's to bring in
    /// (`SourceTextHosting.chooseImagesToInsert()`, `drawSketchToInsert()`).
    func edit(in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        switch self {
        case .indent, .outdent:
            SourceCommands.shiftItems(outward: self == .outdent, in: text, selection: selection, states: states)
        case .moveUp, .moveDown:
            SourceCommands.moveLines(down: self == .moveDown, in: text, selection: selection, states: states)
        case .toggle(let format):
            SourceCommands.toggle(format, in: text, selection: selection, states: states)
        case .style(let style):
            SourceCommands.apply(style, in: text, selection: selection, states: states)
        case .insert(.image), .insert(.sketch):
            nil
        case .insert(.footnote):
            SourceCommands.footnote(
                label: SourceCommands.footnoteLabel(in: text, states: states), in: text, selection: selection, states: states
            )
        case .insert(let command):
            SourceCommands.insert(command, in: text, selection: selection, states: states)
        }
    }

    /// Whether the command can act on `text`.
    func canAct(in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> Bool {
        switch self {
        case .indent, .outdent:
            SourceCommands.canShiftItems(outward: self == .outdent, in: text, selection: selection, states: states)
        case .moveUp, .moveDown:
            SourceCommands.canMoveLines(down: self == .moveDown, in: text, selection: selection, states: states)
        case .toggle(let format):
            SourceCommands.canToggle(format, in: text, selection: selection, states: states)
        case .style(let style):
            SourceCommands.canApply(style, in: text, selection: selection, states: states)
        case .insert(let command):
            SourceCommands.canInsert(command, in: text, selection: selection, states: states)
        }
    }

    /// The lines above and below the selection the check reads.
    var readsLines: (previous: Int, next: Int) {
        switch self {
        case .moveUp:
            (1, 0)
        // Quote looks at the lines either side of the selection, for a table it would cut or take in; lists, below.
        case .style(.quote):
            (1, 1)
        case .style(.bulletedList), .style(.numberedList), .style(.taskList):
            (0, 1)
        // Images look either side of the selection, for a table they'd cut.
        case .insert(.image), .insert(.sketch):
            (1, 1)
        default:
            (0, 0)
        }
    }

    /// Whether the check reads the front matter.
    var readsHeader: Bool {
        self == .insert(.frontMatter) || self == .insert(.tags)
    }
}
