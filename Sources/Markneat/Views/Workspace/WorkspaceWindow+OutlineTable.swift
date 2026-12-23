import AppKit
import MarkneatKit
import SwiftUI

/// The outline's headings in an AppKit table, which asks for rows only as they show. A SwiftUI `List` diffs every row
/// through SwiftUI's view graph whenever the headings change: a 100 MB file's 300,000 headings ran the graph out of
/// memory and crashed the app.
///
/// A click, or Return on the row the arrow keys chose, takes the file to that heading, as does VoiceOver's press on a
/// row; nothing stays selected, since the keyboard goes to the file.
struct OutlineTable: NSViewRepresentable {
    let headings: [OutlineHeading]
    let jump: (OutlineHeading) -> Void

    func makeCoordinator() -> OutlineTableCoordinator {
        OutlineTableCoordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = OutlineTableView()
        table.addTableColumn(NSTableColumn(identifier: OutlineTableCoordinator.column))
        table.headerView = nil
        table.style = .sourceList
        table.backgroundColor = .clear
        table.allowsEmptySelection = true
        // As tall as the sidebar's rows beside it at the default sidebar size.
        table.rowSizeStyle = .custom
        table.rowHeight = 32
        // A floating group row draws a bar and a rule behind "Outline" once the rows scroll under it.
        table.floatsGroupRows = false
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.action = #selector(OutlineTableCoordinator.clicked(_:))
        table.pressSelected = { [weak coordinator = context.coordinator] in coordinator?.pressSelected() }
        context.coordinator.table = table

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(headings: headings, jump: jump)
    }
}

/// `OutlineTable`'s rows: an "Outline" group row, then a row per heading.
@MainActor
final class OutlineTableCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let column = NSUserInterfaceItemIdentifier("heading")
    static let indentPerLevel: CGFloat = 12

    weak var table: NSTableView?
    private(set) var headings: [OutlineHeading] = []
    /// The shallowest heading's level, which sits at the edge, so a file of `##` sections doesn't start indented.
    private var top = 1
    private var jump: (OutlineHeading) -> Void = { _ in }

    func update(headings: [OutlineHeading], jump: @escaping (OutlineHeading) -> Void) {
        self.jump = jump
        guard headings != self.headings else {
            return
        }
        self.headings = headings
        top = headings.lazy.map(\.level).min() ?? 1
        table?.reloadData()
    }

    /// The heading row `row` shows, or `nil` for the group row.
    func heading(atRow row: Int) -> OutlineHeading? {
        row >= 1 && row <= headings.count ? headings[row - 1] : nil
    }

    @objc func clicked(_ sender: NSTableView) {
        take(heading(atRow: sender.clickedRow))
    }

    func pressSelected() {
        guard let table else {
            return
        }
        take(heading(atRow: table.selectedRow))
    }

    private func take(_ heading: OutlineHeading?) {
        guard let heading else {
            return
        }
        table?.deselectAll(nil)
        jump(heading)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        headings.count + 1
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        row == 0
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        row != 0
    }

    /// The title, so typing a heading's start finds it: without it, a view-based table makes each row's view to read.
    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        heading(atRow: row)?.title
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let heading = heading(atRow: row) else {
            let header = tableView.makeView(withIdentifier: OutlineGroupCell.identifier, owner: nil) as? OutlineGroupCell
                ?? OutlineGroupCell()
            return header
        }
        let cell = tableView.makeView(withIdentifier: OutlineHeadingCell.identifier, owner: nil) as? OutlineHeadingCell
            ?? OutlineHeadingCell()
        cell.show(heading, indent: CGFloat(heading.level - top) * Self.indentPerLevel) { [weak self] in
            self?.take(heading)
        }
        return cell
    }
}

/// A heading's row: its title on one line, indented by level, bold to level 2, and a button to VoiceOver.
final class OutlineHeadingCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("outlineHeading")

    private let label = NSTextField(labelWithString: "")
    private var leading: NSLayoutConstraint?
    private var press: () -> Void = {}

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setAccessibilityElement(false)
        addSubview(label)
        textField = label
        let leading = label.leadingAnchor.constraint(equalTo: leadingAnchor)
        self.leading = leading
        NSLayoutConstraint.activate([
            leading,
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(_ heading: OutlineHeading, indent: CGFloat, press: @escaping () -> Void) {
        let title = heading.title.isEmpty ? "Untitled Heading" : heading.title
        label.stringValue = title
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: heading.level <= 2 ? .semibold : .regular)
        label.textColor = heading.title.isEmpty ? .secondaryLabelColor : .labelColor
        leading?.constant = indent
        toolTip = heading.title
        // Else VoiceOver reads the tooltip, the title again, after the label.
        setAccessibilityHelp("")
        setAccessibilityLabel("\(title), heading level \(heading.level)")
        self.press = press
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}

/// Takes Return and Enter on the selected row as a press (Space goes to typing a heading's title), and a click in a
/// window not in front as a click on its row, as the sidebar's rows take one. A row the arrow keys chose lets go with
/// the keyboard, so it never stands for the heading the file shows.
private final class OutlineTableView: NSTableView {
    var pressSelected: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            deselectAll(nil)
        }
        return resigned
    }

    override func keyDown(with event: NSEvent) {
        // Return and the keypad's Enter.
        if event.keyCode == 36 || event.keyCode == 76, selectedRow >= 0 {
            pressSelected()
        } else {
            super.keyDown(with: event)
        }
    }
}

/// The "Outline" header over the headings.
private final class OutlineGroupCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("outlineGroup")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        let label = NSTextField(labelWithString: "Outline")
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
