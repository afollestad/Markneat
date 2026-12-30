import AppKit
@testable import MarkneatEditor
import MarkneatKit
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Here because these host windows, which only this suite does in this target.
extension SnapshotTests {
    /// The open note taking its name moves its row past the one being renamed, whose field keeps the keyboard and what's
    /// typed so far.
    @Test(arguments: [("Plan.md", "Aardvark"), ("Welcome.md", "Zebra")])
    @MainActor
    func aRenamesFieldStaysAsTheOpenNoteIsNamed(renamed: String, title: String) async throws {
        let hosted = try await HostedWorkspace(files: ["Untitled.md": "# \(title)\n", renamed: "Text.\n"], open: "Untitled.md")
        defer { hosted.close() }
        let window = hosted.window
        #expect(hosted.host.makeFirstResponder(try await hosted.list().canvas))
        window.beginRename(renamed)
        let field = { (hosted.host.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0 : nil } }
        #expect(await hosted.settle { field() != nil })
        let editor = try #require(field())
        editor.insertText("Half", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        let place = editor.convert(editor.bounds, to: nil).minY

        hosted.app.services.workspaceState.setAutoNamed(true, "Untitled.md", in: window.workspace)
        await window.autoName()
        #expect(window.openFile == "\(title).md")
        #expect(await hosted.settle { field().map { $0.convert($0.bounds, to: nil).minY != place } ?? true })
        #expect(field()?.string == "Half")
        #expect(window.renaming == renamed)
        #expect(window.node(at: renamed) != nil, "Not saved yet")
        await window.deactivate()
    }

    /// New Folder's row comes in with its name open for typing, which would go into the open note otherwise.
    @Test(arguments: HiddenRow.allCases + [nil])
    @MainActor
    func newFolderOpensItsNameForTyping(hidden: HiddenRow?) async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "Text.\n"], open: "Note.md")
        defer { hosted.close() }
        #expect(hosted.host.makeFirstResponder(try await hosted.list().canvas))
        let parent = try await hosted.hideRow("In", by: hidden)
        await hosted.window.newFolder(in: parent)
        #expect(await hosted.settle { hosted.renameField?.string == "untitled folder" })
        _ = await hosted.settle { false }
        #expect(hosted.renameField?.string == "untitled folder", "Scrolled away again")
        await hosted.window.deactivate()
    }

    /// File ▸ Rename… brings up a row that isn't showing, whose field nothing else would open, or end.
    @Test(arguments: HiddenRow.allCases)
    @MainActor
    func renamingTheSelectedItemShowsItsRow(hidden: HiddenRow) async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "Text.\n"], open: "Note.md")
        defer { hosted.close() }
        let parent = try await hosted.hideRow("Zebra", by: hidden)
        hosted.window.selectedPath = WorkspaceWindowModel.join(parent, "Zebra")
        _ = await hosted.settle { false }
        await hosted.window.renameSelected()
        #expect(await hosted.settle { hosted.renameField?.string == "Zebra" })
        _ = await hosted.settle { false }
        #expect(hosted.renameField?.string == "Zebra", "Scrolled away again")
        await hosted.window.deactivate()
    }
}

/// What keeps an item's row in the sidebar from showing.
enum HiddenRow: CaseIterable {
    case hiddenSidebar, search, tagFilter, closedFolder, scrolledAway
}

private extension HostedWorkspace {
    /// The text of the rename's field that has the keyboard, if one on screen does.
    var renameField: NSTextView? {
        guard let editor = host.firstResponder as? NSTextView, editor.isFieldEditor,
              editor.delegate as? NSTextField is SelfFocusingTextField, !editor.isHiddenOrHasHiddenAncestor,
              !editor.visibleRect.isEmpty else {
            return nil
        }
        return editor
    }

    /// Makes a folder called `name` whose row doesn't show, and returns the folder it's in.
    func hideRow(_ name: String, by hidden: HiddenRow?) async throws -> String {
        let parent = hidden == .closedFolder ? "Shut" : ""
        // Past the bottom of the list as well, but where nothing hides it.
        let others = hidden == nil ? [] : (0..<40).map { "Folder \($0)" }
        for folder in others + [WorkspaceWindowModel.join(parent, name)] {
            try FileManager.default.createDirectory(at: notes.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        await window.reveal(folder: "")
        switch hidden {
        case .hiddenSidebar: window.columnVisibility = .detailOnly
        case .search: window.searchQuery = "Text"
        case .tagFilter: window.setFiltering(true, by: "tag")
        case .closedFolder, .scrolledAway, nil: break
        }
        _ = await settle { false }
        return parent
    }
}
