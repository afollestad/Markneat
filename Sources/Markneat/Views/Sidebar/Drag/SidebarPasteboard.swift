import AppKit
import MarkneatKit
import MarkneatUI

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
        // Bridged to `URL`, a file reference URL (`/.file/id=…`) an app may give reads as its path.
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return SidebarDropPayload(item: item, files: files)
    }

    /// What a drag out of the list (`SidebarDragController.handOff()`) puts on its pasteboard, which `payload(on:)`
    /// reads back.
    static func item(for handOff: SidebarHandOff) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(handOff.url.absoluteString, forType: .fileURL)
        if let data = try? JSONEncoder().encode(handOff.item) {
            item.setData(data, forType: .markneatSidebarItem)
        }
        return item
    }
}
