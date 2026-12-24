import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images and sketches asked for in source mode, going in after another device's edit reloaded the file.
extension EditorWindowTests {
    enum SourceInsert: CaseIterable, Sendable {
        case sketch
        case picked
        case copying

        var markdown: String {
            switch self {
            case .sketch: "<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"40\" height=\"20\">"
            case .picked, .copying: "![shot](assets/shot.png)"
            }
        }
    }

    /// An insert asked for in a source view, held on its way until `finish()`.
    @MainActor
    private final class HeldInsert {
        let controller = SourceEditorController()
        let changes = TextChanges()
        let insert: SourceInsert
        let folder: TemporaryFolder
        private let elsewhere: TemporaryFolder
        private let shot: URL
        private let canvas: SketchCanvas
        private let panel = ImagePanel()
        private var hold: HeldReads?
        private var windows: [NSWindow] = []

        init(_ insert: SourceInsert, in text: String, over selection: NSRange) async throws {
            self.insert = insert
            folder = try TemporaryFolder()
            elsewhere = try TemporaryFolder()
            shot = elsewhere.url.appendingPathComponent("shot.png")
            try EditorWindowTests.png(width: 4, height: 4).write(to: shot)
            canvas = try SketchCanvas(answer: EditorWindowTests.sketch(width: 40, height: 20))
            canvas.holds = true
            controller.drawSketch = { [canvas] in await canvas.draw($0, $1) }
            controller.chooseImages = { [panel] in await panel.choose() }
            controller.onTextChange = { [changes] in changes.count += 1 }
            controller.onImagesRefused = { [changes] _ in changes.count += 1 }
            controller.load(text)
            let view = try show()
            view.setSelectedRange(selection)
            switch insert {
            case .sketch:
                view.drawSketchToInsert()
                try await waitUntil { [canvas] in canvas.opened.count == 1 }
            case .picked:
                view.chooseImagesToInsert()
                try await waitUntil { [panel] in panel.isOpen }
            case .copying:
                let hold = HeldReads(of: shot)
                self.hold = hold
                try #require(view.insertImages([.file(shot)]) != nil)
                try await waitUntil { hold.state.holding == 1 }
            }
        }

        /// Shows the file in a view built afresh.
        @discardableResult
        func show() throws -> SourceTextView {
            windows.append(EditorWindowTests.host(controller, imageDirectory: folder.url))
            return try #require(controller.textView)
        }

        /// The text once the insert went in, or was refused.
        func finish() async throws -> String {
            switch insert {
            case .sketch: canvas.release()
            case .picked: panel.answer([shot])
            case .copying: hold?.letGo()
            }
            try await waitUntil { [changes] in changes.count == 1 }
            await controller.sketching?.value
            _ = await controller.imageImport?.value
            return controller.currentText()
        }

        func close() {
            hold?.stop()
            windows.forEach { $0.close() }
            folder.cleanUp()
            elsewhere.cleanUp()
        }
    }

    @Test(arguments: SourceInsert.allCases, [false, true])
    func aSourceInsertGoesWhereItWasAskedForAcrossAReload(insert: SourceInsert, hasFrontMatter: Bool) async throws {
        let (header, reloaded) = hasFrontMatter ? ("---\ntitle: A\n---\n", "---\ntitle: Another\n---\n") : ("", "")
        let caret = NSRange(location: header.utf16.count + 8, length: 0)
        let held = try await HeldInsert(insert, in: header + "Intro.\n\nAfter.\n", over: caret)
        defer { held.close() }

        held.controller.load(reloaded + "Intro, longer.\n\nNew.\n\nAfter.\n\nLast.\n")
        #expect(try await held.finish() == reloaded + "Intro, longer.\n\nNew.\n\n\(insert.markdown)After.\n\nLast.\n")

        // Its insert in, a reload starts at the top again.
        held.controller.load("Intro.\n\nAfter.\n")
        #expect(held.controller.selectedLocation() == 0)
    }

    @Test(arguments: SourceInsert.allCases)
    func aSourceInsertGoesWhereTheCaretWentSinceAReload(insert: SourceInsert) async throws {
        let held = try await HeldInsert(insert, in: "Intro.\n\nAfter.\n", over: NSRange(location: 8, length: 0))
        defer { held.close() }

        held.controller.load("Intro.\n\nNew.\n\nAfter.\n")
        held.controller.textView?.setSelectedRange(NSRange(location: 8, length: 0))
        #expect(try await held.finish() == "Intro.\n\n\(insert.markdown)New.\n\nAfter.\n")
    }

    /// One still copying goes after it: the text isn't as it was.
    @Test(arguments: [SourceInsert.sketch, .picked])
    func aSourceInsertReplacesTheSelectionItWasAskedForOverAcrossAReload(insert: SourceInsert) async throws {
        let held = try await HeldInsert(insert, in: "Intro.\n\nAfter all.\n", over: NSRange(location: 8, length: 5))
        defer { held.close() }

        held.controller.load("Intro.\n\nNew.\n\nAfter all.\n")
        #expect(try await held.finish() == "Intro.\n\nNew.\n\n\(insert.markdown) all.\n")
    }

    @Test(arguments: SourceInsert.allCases)
    func aSourceInsertGoesWhereItWasAskedForOnceItsNoteUnlocks(insert: SourceInsert) async throws {
        let held = try await HeldInsert(insert, in: "Intro.\n\nAfter.\n", over: NSRange(location: 8, length: 0))
        defer { held.close() }

        held.controller.letGo()
        #expect(held.controller.currentText().isEmpty)
        held.controller.load("Intro.\n\nAfter.\n")
        #expect(try await held.finish() == "Intro.\n\n\(insert.markdown)After.\n")
    }

    @Test(arguments: SourceInsert.allCases)
    func aSourceInsertGoesWhereItWasAskedForInAViewBuiltAfterAReload(insert: SourceInsert) async throws {
        let held = try await HeldInsert(insert, in: "Intro.\n\nAfter.\n", over: NSRange(location: 8, length: 0))
        defer { held.close() }

        let view = try #require(held.controller.textView)
        held.controller.detach(view)
        held.controller.load("Intro.\n\nNew.\n\nAfter.\n")
        #expect(try held.show() !== view)
        #expect(try await held.finish() == "Intro.\n\nNew.\n\n\(insert.markdown)After.\n")
    }
}
