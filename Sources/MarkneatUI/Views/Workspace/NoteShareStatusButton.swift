import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// The open note's share in its status bar, when it's shared either way: whom it's shared with or by, and who edited it
/// last, opening upward onto the people, the link, and the latest edits.
struct NoteShareStatusButton: View {
    let model: WorkspaceWindowModel
    @State private var showsDetails = false

    var body: some View {
        // Each minute, so "2 min ago" keeps counting.
        TimelineView(.everyMinute) { context in
            NoteShareStatusBody(model: model, tick: context.date, showsDetails: $showsDetails)
        }
    }
}

struct NoteShareStatusLabel: View {
    let status: NoteShareStatus
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 9

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: status.isDetached ? "person.2.slash.fill" : "person.2.fill")
                .font(.system(size: iconSize))
                .accessibilityHidden(true)
            Text(status.line)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
    }
}

struct NoteShareDetails: View {
    let status: NoteShareStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(status.summary)
                .font(.headline)
            if !status.personRows.isEmpty {
                Divider()
                NoteShareSection(title: "People") {
                    ForEach(Array(status.personRows.enumerated()), id: \.offset) { _, person in
                        NoteShareRow(title: person.name, isYou: person.isCurrentUser && person.name != "You", detail: person.detail)
                    }
                }
            }
            if let link = status.linkAccess {
                Divider()
                Label(link, systemImage: "link")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !status.editRows.isEmpty {
                Divider()
                NoteShareSection(title: "Recent Edits") {
                    ForEach(Array(status.editRows.enumerated()), id: \.offset) { _, edit in
                        NoteShareRow(title: edit.name, isYou: false, detail: edit.when)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}

/// A view of its own, so its body, not the timeline's closure, reads the share and redraws as it changes.
private struct NoteShareStatusBody: View {
    let model: WorkspaceWindowModel
    /// The timeline's minute, which redraws it.
    let tick: Date
    @Binding var showsDetails: Bool

    var body: some View {
        if let status = model.openNoteShareStatus() {
            Button {
                showsDetails.toggle()
            } label: {
                NoteShareStatusLabel(status: status)
            }
            .buttonStyle(.plain)
            .help("Who this note is shared with, and its latest edits")
            .popover(isPresented: $showsDetails, arrowEdge: PlatformMetrics.popoverAboveEdge) {
                NoteShareDetailsPopover(model: model)
                    // An iPhone would show it as a sheet, as wide as the screen.
                    .presentationCompactAdaptation(.popover)
            }
            // Or the popover would open by itself once another shared note opens.
            .onDisappear { showsDetails = false }
        }
    }
}

/// The popover's content, following the open note's share and the minutes.
private struct NoteShareDetailsPopover: View {
    let model: WorkspaceWindowModel

    var body: some View {
        TimelineView(.everyMinute) { context in
            NoteShareDetailsBody(model: model, tick: context.date)
        }
    }
}

private struct NoteShareDetailsBody: View {
    let model: WorkspaceWindowModel
    /// As `NoteShareStatusBody.tick`.
    let tick: Date

    var body: some View {
        if let status = model.openNoteShareStatus() {
            // A popover on an iPhone in landscape has room for few rows.
            ViewThatFits(in: .vertical) {
                NoteShareDetails(status: status)
                ScrollView { NoteShareDetails(status: status) }
            }
        }
    }
}

private struct NoteShareSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

private struct NoteShareRow: View {
    let title: String
    /// Marks a named row as this person's.
    let isYou: Bool
    let detail: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            if isYou {
                Text("You")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
