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
