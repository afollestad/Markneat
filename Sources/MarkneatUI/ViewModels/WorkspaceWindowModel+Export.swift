import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import UniformTypeIdentifiers

/// The outline inspector's jumps, and the open file printed, saved as a PDF, or exported as a web page (File menu).
extension WorkspaceWindowModel {
    /// Laying a document out for print shows its progress, with a way to cancel, once it has taken this long: a long
    /// document's blocks, or web images slow to answer.
    static let printProgressDelay = Duration.milliseconds(500)

    // MARK: - Outline

    package func toggleOutline() {
        showsOutline.toggle()
    }

    /// Takes the open file to `heading`: scrolled to the top of the rendered view with the caret at its start, or the
    /// caret on its line in source mode, once what was typed there has reached the session: the heading's place is
    /// read from the text as last committed, and typing above it since would put the caret that far short.
    package func jump(to heading: OutlineHeading) async {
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
        let keyboard = hostWindow?.keyboardHolder
        await document.commitPendingText()
        // A large file's commit parses for seconds, in which the person may have typed on, put the caret elsewhere (or
        // begun composing there), or the keyboard.
        guard jump == outlineJumps, self.document === document, showsSource, document.revision == revision,
              document.editor.selectedLocation() == caret, hostWindow?.keyboardHolder === keyboard,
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
    private func exportedDocument() async -> Exported? {
        guard let open = document, let session = open.session else {
            return nil
        }
        await open.commitPendingText()
        guard self.document === open, !session.isShut, let document = session.document else {
            return nil
        }
        return Exported(document: document, folder: session.url.deletingLastPathComponent(), session: session)
    }

    /// Whether `session`'s note may still be written out, or was locked while the person picked where, which they're told.
    private func mayExport(_ session: DocumentSession, to url: URL) -> Bool {
        guard session.isShut else {
            return true
        }
        error = WorkspaceError("Couldn't Export “\(url.lastPathComponent)”", message: "The note was locked. Unlock it, then export it again.")
        return false
    }

    /// The theme exports and printing take their look from: Settings ▸ Appearance's, in the app's accent.
    private var exportTheme: EditorTheme {
        EditorTheme(services.settings.settings, accent: PlatformColors.accent)
    }

    /// File ▸ Export as HTML…: a page beside a folder of its images, wherever the person saves it.
    package func exportHTML() async {
        guard let exported = await exportedDocument() else {
            return
        }
        // The file's name as its document was read: another file may open while the person picks where it goes.
        let title = exportTitle
        await editor.system.exportFile(suggestedName: title + ".html", type: .html, in: hostWindow) { url in
            guard mayExport(exported.session, to: url) else {
                return false
            }
            // Its own keys, so a relock meanwhile leaves no image out.
            let keys = services.sessions.keys.map { NoteKeyring($0.all) }
            do {
                let css = ExportStyle.css(for: exportTheme)
                try await HTMLExporter.export(exported.document, title: title, css: css, imagesIn: exported.folder, keys: keys, to: url)
                return true
            } catch {
                self.error = WorkspaceError("Couldn't Export “\(url.lastPathComponent)”", error)
                return false
            }
        }
    }

    /// File ▸ Export as PDF…: the document as it prints, saved where the person says.
    package func exportPDF() async {
        await runPrint(savingPDF: true)
    }

    /// File ▸ Print…: the print panel, over the document laid out on the paper Page Setup chose.
    package func printDocument() async {
        await runPrint(savingPDF: false)
    }

    /// Whether a print or PDF is under way, from asking where a PDF goes until the print panel closes: File ▸ Print… and
    /// Export as PDF… are off meanwhile, as one runs at a time.
    package var isPrinting: Bool {
        exporting != nil
    }

    /// Stops a long document's layout for print.
    package func cancelExport() {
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
                self?.printsLockedNote = false
            }
            guard let self, let exported = await exportedDocument() else {
                return
            }
            // The file as ⌘P found it: another may open while the person picks where its PDF goes.
            let paper = Paper(document: exported.document, title: exportTitle, folder: exported.folder, allowsRemoteImages: allowsRemoteImages)
            if exported.session.isProtected {
                printsLockedNote = true
                // Typed in source mode, they've never been shown, which would have kept them so.
                await FileWork.onQueue { ImageReads.keepPrivate(AssetAwareMover.remoteImages(in: exported.document)) }
            }
            guard savingPDF else {
                _ = await print(paper, savingPDFTo: nil)
                return
            }
            await editor.system.exportFile(suggestedName: paper.title + ".pdf", type: .pdf, in: hostWindow) { url in
                guard self.mayExport(exported.session, to: url), !Task.isCancelled else {
                    return false
                }
                return await self.print(paper, savingPDFTo: url)
            }
        }
        exporting = task
        await task.value
    }

    /// Lays `paper` out, then prints it, or saves it as a PDF at `pdf`; `false` when that didn't finish.
    private func print(_ paper: Paper, savingPDFTo pdf: URL?) async -> Bool {
        let layout = editor.printer.layout(
            paper.document,
            title: paper.title,
            theme: exportTheme,
            imageDirectory: paper.folder,
            allowsRemoteImages: paper.allowsRemoteImages
        )
        guard await prepare(layout), isActive, !Task.isCancelled else {
            return false
        }
        let ran = await layout.run(savingPDFTo: pdf, in: hostWindow)
        if !ran, let pdf {
            error = WorkspaceError("Couldn't Export “\(pdf.lastPathComponent)”", message: "The PDF couldn't be saved there.")
        }
        return ran
    }

    /// Lays `layout` out, showing how far it has got once that takes longer than `printProgressDelay`, where the person
    /// can cancel it (`cancelExport()`). `false` once cancelled.
    private func prepare(_ layout: any PrintLayout) async -> Bool {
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
            try await layout.prepare { [weak self] share in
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

private struct Exported {
    let document: MarkdownDocument
    let folder: URL
    let session: DocumentSession
}

/// What prints, as it was when printing began.
private struct Paper {
    let document: MarkdownDocument
    let title: String
    let folder: URL
    let allowsRemoteImages: Bool
}
