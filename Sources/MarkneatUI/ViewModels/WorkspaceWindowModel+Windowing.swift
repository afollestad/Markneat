import MarkneatAppCore
import MarkneatKit

extension WorkspaceWindowModel: WorkspaceWindowing {
    package func finishForQuit() async {
        await stopFolderTransfer()
        await stopImageImports()
        // A move under way finishes first: quitting halfway could leave its notes' links unrewritten.
        await transferring?.value
        document?.renderedEditor.finishFrontMatterInput()
        await commitTyping()
    }

    package func finishForBackground() async {
        await transferring?.value
        await commitTyping()
    }

    package func finishForRelock() async {
        if let session = document?.session, !session.isShut {
            session.lockedInSight = !hidesEditor && !services.notes.isLeft && hostWindow?.isInSight != false
            document?.unlocking = nil
        }
        if let document, document.session?.isProtected == true {
            // First: a sketch waits its turn behind them, and one still downloading would keep the notes open.
            await stopImageImports()
            editor.system.finishSketch(in: hostWindow)
            await document.renderedEditor.sketching?.value
            await document.editor.sketching?.value
            document.renderedEditor.finishFrontMatterInput()
        }
        if printsLockedNote || document?.session?.isProtected == true {
            cancelExport()
            editor.system.endPrint(in: hostWindow)
        }
        await finishForBackground()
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
