import Foundation
import MarkneatKit

/// What the open note's status bar and its popover say about its share, as of `now`: whom it reaches, what its link
/// lets people do, and its latest edits.
package struct NoteShareStatus: Equatable {
    enum Side: Equatable {
        /// This person shares it, with `count` people besides themselves (`ShareAudience.people`).
        case sharing(count: Int)
        case received(ownerName: String?, isReadOnly: Bool, canInvite: Bool, isDetached: Bool)
    }

    package struct Person: Equatable {
        package let name: String
        package let isCurrentUser: Bool
        /// What they may do, and whether they've yet to accept; `nil` for a count of invitations, and for an owner known only
        /// as one.
        package let detail: String?
    }

    package struct Edit: Equatable {
        package let name: String
        package let when: String
    }

    let side: Side
    let people: [SharePerson]
    let byLink: Bool
    let linkCanEdit: Bool
    let edits: [ShareEdit]
    let now: Date

    init(side: Side, people: [SharePerson], byLink: Bool, linkCanEdit: Bool, edits: [ShareEdit], now: Date) {
        self.side = side
        self.people = people
        self.byLink = byLink
        self.linkCanEdit = linkCanEdit
        self.edits = edits
        self.now = now
    }

    init(_ audience: ShareAudience, edits: [ShareEdit], now: Date) {
        self.init(
            side: .sharing(count: audience.people), people: audience.members, byLink: audience.byLink, linkCanEdit: audience.linkCanEdit,
            edits: edits, now: now
        )
    }

    init(_ note: ReceivedNote, edits: [ShareEdit], now: Date) {
        let side = Side.received(
            ownerName: note.ownerName ?? note.members.first { $0.role == .owner }?.name,
            isReadOnly: note.isReadOnly,
            canInvite: note.canInvite,
            isDetached: note.isDetached
        )
        self.init(side: side, people: note.members, byLink: note.byLink, linkCanEdit: note.linkCanEdit, edits: edits, now: now)
    }

    package var isDetached: Bool {
        if case .received(_, _, _, isDetached: true) = side {
            return true
        }
        return false
    }

    package var line: String {
        [summary, lastEdit].compactMap(\.self).joined(separator: " · ")
    }

    package var summary: String {
        switch side {
        case .sharing(let count):
            audience(count: count).map { "Shared with \($0)" } ?? "Shared"
        case .received(let ownerName, let isReadOnly, _, let isDetached):
            Self.receivedSummary(ownerName: ownerName, isReadOnly: isReadOnly, isDetached: isDetached)
        }
    }

    /// A received note's summary, which its sidebar mark says too.
    package static func receivedSummary(ownerName: String?, isReadOnly: Bool, isDetached: Bool) -> String {
        if isDetached {
            return "No longer shared with you"
        }
        return (ownerName.map { "Shared by \($0)" } ?? "Shared with you") + (isReadOnly ? " · view only" : "")
    }

    /// `nil` before any edit is known.
    var lastEdit: String? {
        edits.first.map { "\(Self.name(of: $0, inSentence: true)) edited \(Self.when($0.date, now: now, inSentence: true))" }
    }

    /// Everyone the share names, owner first, with invitations that give no name as one count.
    package var personRows: [Person] {
        var rows: [Person] = []
        var unnamedInvites = 0
        for person in people {
            let known = knownName(of: person)
            if known == nil, person.role == .owner, !person.isCurrentUser {
                rows.append(Person(name: "Owner", isCurrentUser: false, detail: nil))
                continue
            }
            guard let name = known ?? (person.isCurrentUser ? "You" : person.hasAccepted ? "Someone" : nil) else {
                unnamedInvites += 1
                continue
            }
            let access = person.role == .owner ? "Owner" : person.canEdit ? "Can edit" : "View only"
            rows.append(Person(name: name, isCurrentUser: person.isCurrentUser, detail: person.hasAccepted ? access : "Invited · " + access))
        }
        if unnamedInvites > 0 {
            rows.append(Person(name: "\(unnamedInvites) invited", isCurrentUser: false, detail: nil))
        }
        return rows
    }

    /// What anyone with the link may do; `nil` for those who can't share it.
    package var linkAccess: String? {
        if case .received(_, _, let canInvite, let isDetached) = side, !canInvite || isDetached {
            return nil
        }
        return byLink ? "Anyone with the link can \(linkCanEdit ? "edit" : "view")" : "Only people invited can open it"
    }

    package var editRows: [Edit] {
        edits.map { Edit(name: Self.name(of: $0, inSentence: false), when: Self.when($0.date, now: now, inSentence: false)) }
    }

    package static func when(_ date: Date, now: Date, inSentence: Bool, calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        let minutes = Int(seconds / 60)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if seconds < 60 {
            return "just now"
        }
        if seconds < 3600 {
            return "\(minutes) min ago"
        }
        // A day clocks go back on is 25 hours long.
        if seconds < 86400 || days == 0 {
            return "\(minutes / 60) hr ago"
        }
        if days < 7 {
            return days <= 1 ? "yesterday" : "\(days) days ago"
        }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let day = sameYear ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(date: .abbreviated, time: .omitted)
        return inSentence ? "on " + day : day
    }

    private var ownerName: String? {
        if case .received(let ownerName, _, _, _) = side {
            return ownerName
        }
        return nil
    }

    private func knownName(of person: SharePerson) -> String? {
        person.name ?? person.contact ?? (person.role == .owner ? ownerName : nil)
    }

    private static func name(of edit: ShareEdit, inSentence: Bool) -> String {
        if edit.isCurrentUser {
            return "You"
        }
        return edit.name ?? (edit.isOwner ? inSentence ? "The owner" : "Owner" : "Someone")
    }

    /// The people besides this person, as in "Ann, Ben and 3 others"; `count` stands in until a fetch brings their names.
    private func audience(count: Int) -> String? {
        let others = people.filter { $0.role != .owner }
        guard !others.isEmpty else {
            if count > 0 {
                return count == 1 ? "1 person" : "\(count) people"
            }
            return byLink ? "anyone with the link" : nil
        }
        let names = others.compactMap { $0.name ?? $0.contact }
        if names.count == others.count, names.count <= 3 {
            return Self.joined(names)
        }
        let shown = Array(names.prefix(2))
        let rest = others.count - shown.count
        guard !shown.isEmpty else {
            return rest == 1 ? "1 person" : "\(rest) people"
        }
        return Self.joined(shown + [rest == 1 ? "1 other" : "\(rest) others"])
    }

    private static func joined(_ items: [String]) -> String {
        guard items.count > 1 else {
            return items.first ?? ""
        }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }
}
