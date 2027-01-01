import Foundation
import MarkneatAppCore
import MarkneatKit

extension WorkspaceWindowModel: WorkspaceWindowing {
    package var name: String {
        services.name(of: workspace)
    }

    package var title: String {
        document.flatMap { $0.session?.isShut == true ? nil : $0.frontMatterTitle } ?? openFile.map { ($0 as NSString).lastPathComponent } ?? name
    }

    /// The window that showed the workspace before this one is done closing: a move it ended may have taken pins, open
    /// folders, and the note this one waits for elsewhere.
    func previousWindowClosed() {
        refreshPinnedPaths()
        expandedFolders = services.workspaceState.state(for: workspace).expandedFolders
        let reopens = reopensLastNote
        reopensLastNote = false
        showing = Task { [showing] in
            await showing?.value
            await loadTree()
            let state = services.workspaceState.state(for: workspace)
            if case .elsewhere = document?.content, let moved = state.selectedFile, moved != openFile {
                if selectedPath == openFile {
                    await reveal(moved).value
                } else {
                    await open(moved)
                }
            } else if reopens, selectedPath == nil, openFile == nil, renaming == nil, searchQuery.isEmpty, let note = state.lastNote {
                // On the iPhone it comes over the list, ending what's typed there.
                await reveal(note).value
            }
        }
    }

    package func suspendWatching() {
        monitor?.suspend()
    }

    package func resumeWatching() {
        monitor?.resume()
        showAgain()
        followFileAlone()
    }

    package func finishForQuit() async {
        openFileShown()
        await stopFolderTransfer()
        await stopImageImports()
        // A move under way finishes first: quitting halfway could leave its notes' links unrewritten.
        await transferring?.value
        document?.renderedEditor.finishFrontMatterInput()
        await commitTyping()
    }

    package func finishForBackground() async {
        openFileShown()
        await transferring?.value
        await commitTyping()
    }

    package func finishForGate() async {
        // Hidden since the first of a relock's two calls, which said whether it was in sight.
        guard document?.session?.isGated != true else {
            return
        }
        if let session = document?.session, !session.isShut {
            session.lockedInSight = !hidesEditor && !services.notes.isLeft && hostWindow?.isInSight != false
            document?.unlocking = nil
        }
        if let document, document.session?.isProtected == true {
            // First: a sketch waits its turn behind them, and one still downloading would keep the notes open.
            await stopImageImports()
            await finishSketch()
            document.renderedEditor.finishFrontMatterInput()
        }
        if printsLockedNote || document?.session?.isProtected == true {
            cancelExport()
            editor.system.endPrint(in: hostWindow)
        }
        if document?.session?.isProtected == true {
            await document?.commitPendingText()
        }
    }

    /// Ends the canvas open over the window, as its Done does, and waits for what's drawn to go into the note, which takes
    /// the editor still showing it. One whose file is still being read doesn't open.
    package func finishSketch() async {
        document?.renderedEditor.readingSketch?.cancel()
        // It waits its turn behind these, which may be downloading; once drawn, it's one of them.
        if canvas != nil {
            await stopImageImports()
        }
        editor.system.finishSketch(in: hostWindow)
        await document?.renderedEditor.sketching?.value
        await document?.editor.sketching?.value
    }

    private func commitTyping() async {
        await document?.commitPendingText()
        await flushTags()
    }
}

extension WindowDirectory {
    var windowModels: [WorkspaceWindowModel] {
        models.compactMap { $0 as? WorkspaceWindowModel }
    }

    func windowModel(for workspace: WorkspaceRef) -> WorkspaceWindowModel? {
        model(for: workspace) as? WorkspaceWindowModel
    }

    func platformWindow(of model: WorkspaceWindowModel) -> PlatformWindow? {
        window(of: model) as? PlatformWindow
    }
}
