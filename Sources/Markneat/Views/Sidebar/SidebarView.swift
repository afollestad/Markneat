import AppKit
import MarkneatKit
import SwiftUI

/// The workspace's folders and Markdown files, with the iCloud workspaces and Open menus in its footer. Selection,
/// expansion, and every file command route through `WorkspaceWindowModel`.
struct SidebarView: View {
    @Bindable var model: WorkspaceWindowModel
    @State private var drag: SidebarDragController
    @State private var searchFocus = SidebarSearchFocus()
    @State private var preview: SidebarRowPreviewController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appAccent) private var accent

    /// `drag` is for tests, which drive the drag and clicks through it: synthesized mouse events never reach a `List`
    /// row.
    init(model: WorkspaceWindowModel, drag: SidebarDragController? = nil) {
        self.model = model
        let drag = drag ?? SidebarDragController(model: model, system: .live)
        _drag = State(initialValue: drag)
        _preview = State(
            initialValue: SidebarRowPreviewController(
                clock: model.services.clock,
                presenter: SidebarRowPopover(drag: drag)
            ) { [weak drag, weak model] in
                // Hover reaches rows under a drag, a sheet, Quick Open, the tag picker, or another app; the popover would cover
                // a rename's field.
                guard let drag, let model, let window = drag.listHost.view?.window else {
                    return false
                }
                return window.isKeyWindow && window.attachedSheet == nil && NSApp.modalWindow == nil && !model.showsQuickOpen
                    && !model.showsTagPicker && drag.isIdle && model.renaming == nil && NSEvent.pressedMouseButtons == 0
            }
        )
    }

    var body: some View {
        // One view, not a `Group`, which would give each branch bars of its own: the search field would lose the
        // keyboard as the results replace the files.
        ZStack {
            if !model.searchQuery.isEmpty {
                SidebarSearchResults(model: model)
            } else {
                // One list for the files and the notes the tag filters list, whose table keeps the keyboard as they swap.
                dragHost(
                    List(selection: selection) {
                        if model.tagFilters.isEmpty {
                            SidebarFolderContents(folder: "", depth: 0, model: model)
                        } else {
                            SidebarFilteredFiles(model: model)
                        }
                    }
                    .listStyle(.sidebar)
                    .contextMenu {
                        if model.tagFilters.isEmpty {
                            SidebarCreateMenu(folder: "", model: model)
                        }
                    }
                    .overlay {
                        if model.tagFilters.isEmpty {
                            SidebarEmptyStates(model: model)
                        } else {
                            SidebarFilteredEmptyStates(model: model)
                        }
                    }
                )
            }
        }
        // Edit ▸ Find ▸ Find in Workspace… (⇧⌘F) searches every Markdown file's text.
        .safeAreaBar(edge: .top, spacing: 0) {
            SidebarSearchBar(model: model, focus: searchFocus)
        }
        .onChange(of: model.wantsSearchFocus, initial: true) { takeSearchFocus() }
        .onChange(of: model.wantsListFocus, initial: true) { takeListFocus() }
        // The files and each set of notes the tag filters list share a table, which would keep the offset of the one before.
        .onChange(of: model.tagFilterKeys) { drag.listHost.scrollToTop() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter(model: model)
        }
    }

    /// The list's selection, which a drag hides while it holds the selected row: the table draws the highlight, so it
    /// can't fade with the row. Only the table's keys set it, never while a drag is under way; rows select themselves
    /// on a click (`SidebarDragController.click(_:)`).
    private var selection: Binding<String?> {
        Binding(
            get: { [drag, model] in
                model.selectedPath.flatMap { drag.isDragged($0) ? nil : $0 }
            },
            set: { [drag, model] path in
                if drag.isIdle {
                    model.select(path)
                }
            }
        )
    }

    /// The drag's wiring around the list, lifted out of `body` for the type-checker.
    private func dragHost<Content: View>(_ list: Content) -> some View {
        list
            .background { SidebarListHostReader(host: drag.listHost) }
            .overlay { SidebarListGeometryReader(role: .visible) }
            // The list runs under the search field and footer, and its rows' frames with it, so the overlay must too:
            // inset by the safe area, the monitor's points would sit the search field's height above the rows' frames.
            .overlay { SidebarDragOverlay(drag: drag).ignoresSafeArea() }
            .environment(drag)
            .environment(\.sidebarRowPreview, preview)
            .onChange(of: accent, initial: true) { preview.accent = accent }
            .onPreferenceChange(SidebarDragGeometryKey.self) { [drag] geometry in
                // Preference changes arrive on the main thread.
                MainActor.assumeIsolated {
                    drag.geometryChanged(geometry)
                }
            }
            .onChange(of: model.renaming) { _, path in
                if path != nil {
                    drag.teardown()
                    preview.dismiss()
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, reduceMotion in
                drag.reducesMotion = reduceMotion
            }
            .onDisappear {
                drag.teardown()
                preview.teardown()
            }
    }

    /// Puts the keyboard in the search field for Find in Workspace…, once the field shows. The window takes it from
    /// the editor first: typing meant for the field must never go into the document meanwhile.
    private func takeSearchFocus() {
        guard model.wantsSearchFocus else {
            return
        }
        model.wantsSearchFocus = false
        model.hostWindow?.makeFirstResponder(nil)
        searchFocus.ask()
    }

    /// Gives the list the keyboard as `wantsListFocus` asks, unless the list isn't showing (the sidebar hidden, search
    /// results in its place): for a Quick Open pick that shows a file another window has, as picking it here would,
    /// only if nothing has it; for another window's drop, from the editor too, but never from a rename or Quick Open,
    /// whose field would end with what's typed so far.
    private func takeListFocus() {
        guard let request = model.wantsListFocus else {
            return
        }
        model.wantsListFocus = nil
        let isFree = { (window: NSWindow) in window.firstResponder == nil || window.firstResponder === window }
        let mayTake = { (window: NSWindow) in
            request == .always ? model.renaming == nil && !model.showsQuickOpen : isFree(window)
        }
        guard let window = model.hostWindow, mayTake(window), model.searchQuery.isEmpty, drag.listHost.isOnScreen else {
            return
        }
        drag.listHost.focusTable()
    }
}

/// How the sidebar's list asks for the keyboard (`WorkspaceWindowModel.wantsListFocus`).
enum SidebarListFocus: Equatable {
    /// Only if nothing has it, as a Quick Open pick's file would take it.
    case ifFree
    /// From whatever has it but a rename's field or Quick Open, so Edit ▸ Undo reaches the step a drop registered.
    case always
}

/// A folder's rows, each followed by its own children while it's open.
struct SidebarFolderContents: View {
    let folder: String
    let depth: Int
    let model: WorkspaceWindowModel

    var body: some View {
        ForEach(model.children(of: folder)) { node in
            SidebarNodeRow(node: node, depth: depth, model: model)
        }
    }
}

/// New File and New Folder, in `folder`.
struct SidebarCreateMenu: View {
    let folder: String
    let model: WorkspaceWindowModel

    var body: some View {
        Button(MenuCommand.newFile.title) { Task { await model.newFile(in: folder) } }
        Button(MenuCommand.newFolder.title) { Task { await model.newFolder(in: folder) } }
    }
}

struct SidebarEmptyStates: View {
    let model: WorkspaceWindowModel

    var body: some View {
        if model.root == nil {
            EmptyState(
                systemImage: "questionmark.folder",
                title: "Folder Not Found",
                message: "This workspace's folder was moved or deleted."
            ) {
                Button(MenuCommand.open.title) { Task { await model.chooseAndOpen() } }
            }
        } else if model.rootUnreadable {
            EmptyState(
                systemImage: "lock.trianglebadge.exclamationmark",
                title: "Can't Read This Folder",
                message: "Markneat may need permission to open it. Check Privacy & Security in System Settings."
            )
        } else if model.tree?.isLoaded("") == true, model.children(of: "").isEmpty {
            EmptyState(
                systemImage: "doc.text",
                title: "No Markdown Files",
                message: "Markdown files and folders in this workspace show here."
            ) {
                Button(MenuCommand.newFile.title) { Task { await model.newFile() } }
            }
        }
    }
}
