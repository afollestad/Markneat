import MarkneatKit
import SwiftUI
import UIKit

/// The outline's headings in a UIKit table (`OutlinePane`). A tap takes the file to its heading; nothing stays selected.
struct OutlineTable: UIViewRepresentable {
    let headings: [OutlineHeading]
    let jump: (OutlineHeading) -> Void

    func makeCoordinator() -> OutlineTableCoordinator {
        OutlineTableCoordinator()
    }

    func makeUIView(context: Context) -> UITableView {
        let table = UITableView(frame: .zero, style: .plain)
        table.register(UITableViewCell.self, forCellReuseIdentifier: OutlineTableCoordinator.cell)
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.backgroundColor = .clear
        context.coordinator.table = table
        return table
    }

    func updateUIView(_ table: UITableView, context: Context) {
        context.coordinator.update(headings: headings, jump: jump)
    }
}

@MainActor
final class OutlineTableCoordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
    static let cell = "heading"
    static let indentPerLevel: CGFloat = 12

    weak var table: UITableView?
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

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        headings.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "Outline"
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let heading = headings[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cell, for: indexPath)
        var content = cell.defaultContentConfiguration()
        let title = heading.title.isEmpty ? "Untitled Heading" : heading.title
        content.text = title
        content.textProperties.numberOfLines = 1
        let font = UIFont.systemFont(ofSize: 17, weight: heading.level <= 2 ? .semibold : .regular)
        content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: font)
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.textProperties.color = heading.title.isEmpty ? .secondaryLabel : .label
        content.directionalLayoutMargins.leading += CGFloat(heading.level - top) * Self.indentPerLevel
        cell.contentConfiguration = content
        cell.backgroundColor = .clear
        cell.accessibilityLabel = "\(title), heading level \(heading.level)"
        cell.accessibilityTraits = .button
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        jump(headings[indexPath.row])
    }
}
