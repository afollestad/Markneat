import AppKit
import MarkneatKit

extension NSPasteboard.PasteboardType {
    /// A sidebar item this app is dragging (`SidebarDraggedItem`), beside its file URL.
    static let markneatSidebarItem = NSPasteboard.PasteboardType("com.afollestad.markneat.sidebar-item")
}

/// What a drag onto the sidebar carries, as the pasteboard holds it.
enum SidebarPasteboard {
    /// The types the list takes drops of.
    static let types: [NSPasteboard.PasteboardType] = [.markneatSidebarItem, .fileURL]

    /// What `pasteboard` holds for a drop: the sidebar item, if a sidebar of this app put one there, and its file URLs.
    static func payload(on pasteboard: NSPasteboard) -> SidebarDropPayload {
        let item = pasteboard.data(forType: .markneatSidebarItem).flatMap { try? JSONDecoder().decode(SidebarDraggedItem.self, from: $0) }
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return SidebarDropPayload(item: item, files: files)
    }
}
