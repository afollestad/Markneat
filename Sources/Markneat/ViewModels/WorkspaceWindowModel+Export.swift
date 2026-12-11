import AppKit
import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import UniformTypeIdentifiers

/// The outline inspector's jumps, and the open file printed, saved as a PDF, or exported as a web page (File menu).
extension WorkspaceWindowModel {
    /// Laying a document out for print shows its progress, with a way to cancel, once it has taken this long: a long
    /// document's blocks, or web images slow to answer.
    static let printProgressDelay = Duration.milliseconds(500)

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
        guard let (document, folder) = await exportedDocument() else {
            return
        }
        // The file's name as its document was read: another file may open while the person picks where it goes.
        let title = exportTitle
        guard let url = await chooseDestination(extension: "html", type: .html) else {
            return
        }
        do {
            try await HTMLExporter.export(document, title: title, css: ExportStyle.css(for: exportTheme), imagesIn: folder, to: url)
        } catch {
            self.error = WorkspaceError("Couldn't Export “\(url.lastPathComponent)”", error)
        }
    }

    /// File ▸ Export as PDF…: the document as it prints, saved where the person says.
    func exportPDF() async {
        await runPrint(savingPDF: true)
    }

    /// File ▸ Print…: the print panel, over the document laid out on the paper Page Setup chose.
    func printDocument() async {
        await runPrint(savingPDF: false)
    }

    /// Whether a print or PDF is under way, from asking where a PDF goes until the print panel closes: File ▸ Print… and
    /// Export as PDF… are off meanwhile, as one runs at a time.
    var isPrinting: Bool {
        exporting != nil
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

    /// Lays the document out for print, then prints it, or saves it as a PDF where the person says. One at a time: a
    /// second while one runs (`isPrinting`) does nothing.
    private func runPrint(savingPDF: Bool) async {
        guard exporting == nil else {
            return
        }
        let task = Task { [weak self] in
            defer {
                self?.exporting = nil
            }
            guard let self, let (document, folder) = await exportedDocument() else {
                return
            }
            // The file as ⌘P found it: another may open while the person picks where its PDF goes.
            let title = exportTitle
            let allowsRemoteImages = allowsRemoteImages
            var pdf: URL?
            if savingPDF {
                guard let url = await chooseDestination(extension: "pdf", type: .pdf), !Task.isCancelled else {
                    return
                }
                pdf = url
            }
            let view = DocumentPrintView(
                document: document,
                title: title,
                theme: exportTheme,
                imageDirectory: folder,
                allowsRemoteImages: allowsRemoteImages,
                printInfo: NSPrintInfo.shared
            )
            guard await prepare(view), isActive, !Task.isCancelled else {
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

    /// Lays `view` out, showing how far it has got once that takes longer than `printProgressDelay`, where the person
    /// can cancel it (`cancelExport()`). `false` once cancelled.
    private func prepare(_ view: DocumentPrintView) async -> Bool {
        printPrepared = 0
        let clock = services.clock
        let showing = Task { [weak self] in
            guard (try? await clock.sleep(for: Self.printProgressDelay)) != nil, let self, let share = printPrepared else {
                return
            }
            exportProgress = share
        }
        defer {
            showing.cancel()
            printPrepared = nil
            exportProgress = nil
        }
        do {
            try await view.prepare { [weak self] share in
                guard let self else {
                    return
                }
                printPrepared = share
                if exportProgress != nil {
                    exportProgress = share
                }
            }
            return true
        } catch {
            return false
        }
    }
}
