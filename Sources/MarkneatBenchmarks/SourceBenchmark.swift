import AppKit
@_spi(Benchmarks) import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// Source mode on a large document: how long switching to it takes (its text decoded from the file's bytes, loaded, and
/// shown), a jump to the end, a steady scroll, keystrokes in the middle of it, and a jump to the end again after a
/// keystroke at its top, past every line whose state the keystroke could have changed, then Format commands
/// (`commands(in:window:)`).
@MainActor
enum SourceBenchmark {
    struct Report: Codable {
        var megabytes: Int
        var fileMegabytes: Double
        /// Decoding the document's bytes into source mode's text, as switching to it does, then loading and showing it
        /// (`toggleMilliseconds`, the toggle target, is both).
        var decodeMilliseconds: Double
        var loadMilliseconds: Double
        var toggleMilliseconds: Double
        var jumpToEndMilliseconds: Double
        var jumpToEndAfterEditMilliseconds: Double
        var scrollFrameMilliseconds: Percentiles
        var keystrokeMilliseconds: Percentiles
        var commands: Commands
        /// The process's footprint with the document's bytes held but source mode not yet shown, once idle after the
        /// typing, and at its highest by then (`commands`, after, keep text for Undo): source mode's own memory, on top
        /// of the bytes the open file's session holds anyway.
        var memoryBeforeLoadMB: Double
        var memorySettledMB: Double
        var memoryPeakMB: Double
        /// What the process keeps allocated at the same points, which the memory target counts (`ScrollBenchmark.liveHeap()`).
        var liveHeapBeforeLoadMB: Double
        var liveHeapSettledMB: Double
        var conditions: RunConditions
        var gates: [GateResult] = []
    }

    static func run(megabytes: Int) -> Report {
        let conditions = RunConditions.now()
        // The bytes a session holds, which switching to source mode decodes.
        let source = SourceBuffer(Fixtures.rich(megabytes: megabytes))
        let controller = SourceEditorController()
        let window = host(controller)
        let memoryBeforeLoad = ScrollBenchmark.memoryFootprint()
        let liveBeforeLoad = ScrollBenchmark.liveHeap()
        var text = ""
        let decode = timed {
            text = String(utf8: source.bytes)
        }
        let load = timed {
            controller.load(text)
            window.displayIfNeeded()
        }
        text = ""
        guard let contentView = window.contentView, let scrollView = scrollView(in: contentView),
              let textView = scrollView.documentView as? NSTextView else {
            fatalError("Source mode's text view never appeared")
        }
        let jump = timed {
            textView.scrollToEndOfDocument(nil)
            window.displayIfNeeded()
        }
        let scrolling = scroll(scrollView, in: window)
        let keystrokes = type(into: textView, in: window)
        let jumpAfterEdit = jumpToEndAfterEditingTop(textView, in: window)
        ScrollBenchmark.pump(until: DispatchTime.now().uptimeNanoseconds + 3_000_000_000)
        let settled = (memory: ScrollBenchmark.memoryFootprint(), peak: ScrollBenchmark.memoryFootprint(peak: true), live: ScrollBenchmark.liveHeap())
        var report = Report(
            megabytes: megabytes,
            fileMegabytes: Percentiles.round(Double(source.bytes.count) / 1_000_000),
            decodeMilliseconds: Percentiles.round(decode),
            loadMilliseconds: Percentiles.round(load),
            toggleMilliseconds: Percentiles.round(decode + load),
            jumpToEndMilliseconds: Percentiles.round(jump),
            jumpToEndAfterEditMilliseconds: Percentiles.round(jumpAfterEdit),
            scrollFrameMilliseconds: Percentiles(scrolling),
            keystrokeMilliseconds: Percentiles(keystrokes),
            commands: commands(in: textView, window: window),
            memoryBeforeLoadMB: memoryBeforeLoad,
            memorySettledMB: settled.memory,
            memoryPeakMB: settled.peak,
            liveHeapBeforeLoadMB: liveBeforeLoad,
            liveHeapSettledMB: settled.live,
            conditions: conditions.merged(with: .now())
        )
        report.gates = Gates.source(report)
        withExtendedLifetime(source) {}
        return report
    }

    /// Source mode in an off-screen window, laid out and drawn once.
    private static func host(_ controller: SourceEditorController) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: ScrollBenchmark.viewport),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SourceEditorView(
            controller: controller,
            isEditable: true,
            allowsWritingTools: true,
            imageDirectory: nil,
            fontSize: 13,
            checksSpelling: false,
            checksGrammar: false,
            theme: SourceTheme(accent: .systemRed)
        ))
        window.orderFrontRegardless()
        for _ in 0..<2 {
            window.layoutIfNeeded()
            window.displayIfNeeded()
        }
        return window
    }

    /// 120 frames of a steady scroll from the middle.
    private static func scroll(_ scrollView: NSScrollView, in window: NSWindow) -> [Double] {
        let documentHeight = scrollView.documentView?.frame.height ?? 0
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: documentHeight / 2))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        return (0..<120).map { _ in
            timed {
                let origin = scrollView.contentView.bounds.origin
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: origin.y + 12.5))
                scrollView.reflectScrolledClipView(scrollView.contentView)
                window.displayIfNeeded()
            }
        }
    }

    /// 60 keystrokes at a line in the middle of what's shown.
    private static func type(into textView: NSTextView, in window: NSWindow) -> [Double] {
        let visible = textView.enclosingScrollView?.contentView.bounds ?? .zero
        let middle = textView.characterIndexForInsertion(at: NSPoint(x: 40, y: visible.midY))
        textView.setSelectedRange(NSRange(location: middle, length: 0))
        return (0..<60).map { _ in
            timed {
                textView.insertText("a", replacementRange: textView.selectedRange())
                window.displayIfNeeded()
            }
        }
    }

    /// A keystroke at the very top, then the time a jump to the end takes: every line below starts in the state it did,
    /// which the jump needn't read them all again to know.
    private static func jumpToEndAfterEditingTop(_ textView: NSTextView, in window: NSWindow) -> Double {
        textView.scrollToBeginningOfDocument(nil)
        textView.insertText("a", replacementRange: NSRange(location: 0, length: 0))
        window.displayIfNeeded()
        return timed {
            textView.scrollToEndOfDocument(nil)
            window.displayIfNeeded()
        }
    }

    /// Times `work` through Core Animation's commit, so drawing counts.
    static func timed(_ work: () -> Void) -> Double {
        let start = DispatchTime.now()
        autoreleasepool {
            work()
            CATransaction.flush()
        }
        return ScrollBenchmark.milliseconds(since: start)
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView {
            return scrollView
        }
        return view.subviews.lazy.compactMap(scrollView(in:)).first
    }
}
