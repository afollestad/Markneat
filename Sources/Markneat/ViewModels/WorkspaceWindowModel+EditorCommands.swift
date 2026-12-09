import AppKit
import MarkneatEditor

/// Which of the Format, Insert, and Edit commands reach the open file, as the keyboard moves between its views.
extension WorkspaceWindowModel {
    /// Whether the editor showing has the keyboard, so the Format and Insert commands both views answer
    /// (`MarkdownFormattingActions`) reach it. Off anywhere else, where their shortcuts belong to what has the keyboard,
    /// or beep, rather than doing nothing.
    var takesEditorCommands: Bool {
        keyboard == (showsSource ? .source : .rendered)
    }

    /// Whether the toolbar's formatting reaches the open file: the editor showing has the keyboard
    /// (`takesEditorCommands`), over a file it can change. The menus ask the editor which of their items would act as they
    /// open (`MenuTracking`); the toolbar's buttons never open, so over a read-only file they're off here.
    var takesFormatting: Bool {
        takesEditorCommands && document?.session?.isEditable == true
    }

    /// Whether the rendered view has the keyboard, so the commands only it answers (`MarkdownEditorActions`) reach it.
    var takesRenderedCommands: Bool {
        keyboard == .rendered && !showsSource
    }

    /// Whether `command` reaches the editor with the keyboard. In source mode the rendered view's own are off, rather
    /// than on with shortcuts (⌘Return) that silently reach no target.
    func takes(_ command: MenuCommand) -> Bool {
        command.reachesSource ? takesEditorCommands : takesRenderedCommands
    }

    /// What both editors' Format and Insert commands need from the app: the context menu's items and the image picker.
    func connectEditorCommands(of document: OpenDocument) {
        let system = services.system
        let chooseImages: () async -> [URL] = { await system.chooseImages() }
        let onImportingImages: (ImageImportProgress) -> Void = { [weak self] progress in self?.importingImages(progress) }
        let contextMenuItems = { EditorContextMenu.items() }
        document.renderedEditor.chooseImages = chooseImages
        document.renderedEditor.onImportingImages = onImportingImages
        document.renderedEditor.contextMenuItems = contextMenuItems
        document.editor.chooseImages = chooseImages
        document.editor.onImportingImages = onImportingImages
        document.editor.contextMenuItems = contextMenuItems
    }
}
