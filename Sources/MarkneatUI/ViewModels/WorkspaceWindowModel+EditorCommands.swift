import MarkneatEditorCore
import MarkneatKit

/// Which of the Format, Insert, and Edit commands reach the open file, as the keyboard moves between its views.
extension WorkspaceWindowModel {
    /// Where the window's keyboard is, as the open file's commands see it.
    package enum DocumentKeyboard: Equatable {
        /// The rendered view's text: its blocks or its canvas.
        case rendered
        case source
        /// Either view's find bar.
        case findBar
    }

    /// Whether the editor showing has the keyboard, so the Format and Insert commands both views answer
    /// (`MarkdownFormattingActions`) reach it. Off anywhere else, where their shortcuts belong to what has the keyboard,
    /// or beep, rather than doing nothing.
    package var takesEditorCommands: Bool {
        keyboard == (showsSource ? .source : .rendered)
    }

    /// Whether the toolbar's formatting reaches the open file: the editor showing has the keyboard
    /// (`takesEditorCommands`), over a file it can change. The menus ask the editor which of their items would act as they
    /// open (`MenuTracking`); the toolbar's buttons never open, so over a read-only file they're off here.
    package var takesFormatting: Bool {
        takesEditorCommands && document?.session?.isEditable == true
    }

    /// Whether the rendered view has the keyboard, so the commands only it answers (`MarkdownEditorActions`) reach it.
    package var takesRenderedCommands: Bool {
        keyboard == .rendered && !showsSource
    }

    /// Whether `command` reaches the editor with the keyboard. In source mode the rendered view's own are off, rather
    /// than on with shortcuts (⌘Return) that silently reach no target. Images and sketches are kept beside the file.
    package func takes(_ command: MenuCommand) -> Bool {
        guard !isFileAlone || command != .insertImage && command != .insertSketch else {
            return false
        }
        return command.reachesSource ? takesEditorCommands : takesRenderedCommands
    }

    /// What both editors' Format and Insert commands need from the app.
    func connectEditorCommands(of document: OpenDocument) {
        let system = editor.system
        let chooseImages: () async -> ChosenImages = { await system.chooseImages() }
        let drawSketch: (SketchFile?, CGFloat) async -> SketchFile? = { [weak self] editing, width in
            await self?.drawSketch(editing: editing, width: width)
        }
        let onImportingImages: (ImageImportProgress) -> Void = { [weak self] progress in self?.importingImages(progress) }
        let contextMenuItems = editor.editorContextMenu
        let iCloud = services.iCloud
        let assetClaim: () -> (any AssetClaim)? = { [weak document] in
            document?.session.flatMap { iCloud.sync?.assetClaim(for: $0.url) }
        }
        document.renderedEditor.assetClaim = assetClaim
        document.editor.assetClaim = assetClaim
        let noteKey: () -> NoteKey? = { [weak document] in document?.session?.key }
        document.renderedEditor.noteKey = noteKey
        document.editor.noteKey = noteKey
        document.renderedEditor.chooseImages = chooseImages
        document.renderedEditor.drawSketch = drawSketch
        document.renderedEditor.onImportingImages = onImportingImages
        document.renderedEditor.contextMenuItems = contextMenuItems
        document.renderedEditor.onViewReturn = { [weak self] in Task { self?.keyboardMoved() } }
        document.editor.chooseImages = chooseImages
        document.editor.drawSketch = drawSketch
        document.editor.onImportingImages = onImportingImages
        document.editor.contextMenuItems = contextMenuItems
        guard !system.editorsBeep else {
            return
        }
        let onImagesRefused: (Int) -> Void = { [weak self, weak document] count in
            guard let self, let document, self.document === document else {
                return
            }
            imagesRefused(count)
        }
        document.renderedEditor.onImagesRefused = onImagesRefused
        document.editor.onImagesRefused = onImagesRefused
        document.renderedEditor.onSketchRefused = { [weak self, weak document] in
            guard let self, let document, self.document === document else {
                return
            }
            sketchRefused()
        }
    }
}
