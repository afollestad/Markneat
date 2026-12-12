import MarkneatKit
import SwiftUI

/// How many of a note's tasks are checked, on a line of its own under its summary.
package struct SidebarRowTasks: View {
    let summary: FileSummary
    @Environment(\.sidebarRowSize) private var rowSize

    package init(summary: FileSummary) {
        self.summary = summary
    }

    package var body: some View {
        let tasks = summary.tasks
        if tasks.total > 0 {
            SidebarTasksLabel(tasks: tasks, font: SidebarRowSummary.font(for: rowSize))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.trailing, SidebarRowMetrics.trailingGap)
        }
    }
}

/// `font` sizes the box to the text.
struct SidebarTasksLabel: View {
    let tasks: TaskProgress
    let font: Font

    var body: some View {
        // On the baseline, where a symbol centers on the text's capitals; centering frames sets it low, by the descent.
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Image(systemName: tasks.done == tasks.total ? "checkmark.square" : "square")
            Text(verbatim: "\(tasks.done)/\(tasks.total) \(noun) done")
        }
        .font(font)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tasks.done) of \(tasks.total) \(noun) done")
    }

    private var noun: String {
        tasks.total == 1 ? "task" : "tasks"
    }
}
