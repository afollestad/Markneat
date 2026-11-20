import AppKit
import MarkneatEditor
import MarkneatKit
import UniformTypeIdentifiers

/// The outline inspector's jumps, and the open file printed, saved as a PDF, or exported as a web page (File menu).
extension WorkspaceWindowModel {
    /// Documents with more blocks than this show their progress laying out for print, with a way to cancel.
    static let printProgressThreshold = 2_000

    // MARK: - Outline

    func toggleOutline() {
        showsOutline.toggle()
    }

    /// Takes the open file to `heading`: scrolled to the top of the rendered view with the caret at its start, or the
    /// caret on its line in source mode, once what was typed there has reached the session: the heading's place is
    /// read from the text as last committed, and typing above it since would put the caret that far short.
    func jump(to heading: OutlineHeading) async {
        guard let document else {
            return
        }
        outlineJumps += 1
        let jump = outlineJumps
        guard showsSource else {
            document.renderedEditor.jump(toBlock: heading.id, near: heading.leaf)
            return
        }
        // A heading typed into since is a new block once committed, which only the text before can still find.
        let uncommitted = document.session?.hasUncommittedEdits == true ? document.sourceLocation(ofBlock: heading.id, near: heading.leaf) : nil
        document.editor.finishComposition()
        let revision = document.revision
        let caret = document.editor.selectedLocation()
        let keyboard = Self.keyboardHolder(hostWindow?.firstResponder)
        await document.commitPendingText()
        // A large file's commit parses for seconds, in which the person may have typed on, put the caret elsewhere (or
        // begun composing there), or the keyboard.
        guard jump == outlineJumps, self.document === document, showsSource, document.revision == revision,
              document.editor.selectedLocation() == caret, Self.keyboardHolder(hostWindow?.firstResponder) === keyboard,
              let location = document.sourceLocation(ofBlock: heading.id, near: heading.leaf) ?? uncommitted else {
            return
        }
        document.editor.select(location)
        document.editor.focus()
    }

    // MARK: - Export

    /// The open file's name without its extension, which titles exports and printed pages.
    private var exportTitle: String {
        (((openFile ?? "Untitled") as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// The open file's document with everything typed so far, and its folder; `nil` with nothing open.
    private func exportedDocument() async -> (document: MarkdownDocument, folder: URL)? {
        guard let open = document, let session = open.session else {
            return nil
        }
        await open.commitPendingText()
        guard self.document === open, let document = session.document else {
            return nil
        }
        return (document, session.url.deletingLastPathComponent())
    }

    /// The theme exports and printing take their look from: Settings ▸ Appearance's, in the app's accent.
    private var exportTheme: EditorTheme {
        EditorTheme(services.settings.settings, accent: .controlAccentColor)
    }

    /// File ▸ Export as HTML…: a page beside a folder of its images, wherever the person saves it.
    func exportHTML() async {
        guard let (document, folder) = await exportedDocument(),
              let url = await chooseDestination(extension: "html", type: .html) else {
            return
        }
        do {
            try await HTMLExporter.export(document, title: exportTitle, css: ExportStyle.css(for: exportTheme), imagesIn: folder, to: url)
        } catch {
            self.error = WorkspaceError("Couldn't Export “\(url.lastPathComponent)”", error)
        }
    }

    /// File ▸ Export as PDF…: the document as it prints, saved where the person says.
    func exportPDF() async {
        guard let url = await chooseDestination(extension: "pdf", type: .pdf) else {
            return
        }
        await runPrint(savingPDFTo: url)
    }

    /// File ▸ Print…: the print panel, over the document laid out on the paper Page Setup chose.
    func printDocument() async {
        await runPrint(savingPDFTo: nil)
    }

    /// File ▸ Page Setup….
    func pageSetup() async {
        await services.system.runPageSetup(NSPrintInfo.shared, in: services.windows.window(of: self))
    }

    /// Where the person saves an export, named after the file, or `nil` when they cancel.
    private func chooseDestination(extension pathExtension: String, type: UTType) async -> URL? {
        await services.system.chooseExportDestination(
            suggestedName: exportTitle + "." + pathExtension,
            type: type,
            in: services.windows.window(of: self)
        )
    }

    /// Stops a long document's layout for print.
    func cancelExport() {
        exporting?.cancel()
    }

    /// Lays the document out for print, showing progress for a long one, then prints it or saves it as `pdf`. One at a
    /// time: a second ⌘P while the first lays out (or commits what was typed) does nothing.
    private func runPrint(savingPDFTo pdf: URL?) async {
        guard exporting == nil else {
            return
        }
        let task = Task { [weak self] in
            defer {
                self?.exportProgress = nil
                self?.exporting = nil
            }
            guard let self, let (document, folder) = await exportedDocument() else {
                return
            }
            let view = DocumentPrintView(
                document: document,
                title: exportTitle,
                theme: exportTheme,
                imageDirectory: folder,
                allowsRemoteImages: allowsRemoteImages,
                printInfo: NSPrintInfo.shared
            )
            let showsProgress = document.leaves.count > Self.printProgressThreshold
            if showsProgress {
                exportProgress = 0
            }
            do {
                try await view.prepare { [weak self] fraction in
                    if showsProgress {
                        self?.exportProgress = fraction
                    }
                }
            } catch {
                return
            }
            exportProgress = nil
            guard isActive, !Task.isCancelled else {
                return
            }
            let ran = await services.system.run(view.operation(savingPDFTo: pdf), in: services.windows.window(of: self))
            if !ran, let pdf {
                self.error = WorkspaceError("Couldn't Export “\(pdf.lastPathComponent)”", message: "The PDF couldn't be saved there.")
            }
        }
        exporting = task
        await task.value
    }
}
