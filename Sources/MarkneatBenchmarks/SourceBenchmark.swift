import AppKit
@_spi(Benchmarks) import MarkneatEditor
import SwiftUI

/// Source mode on a large document: how long its text takes to load and show, a jump to the end, a steady scroll, and
/// keystrokes in the middle of it.
@MainActor
enum SourceBenchmark {
    struct Report: Codable {
        var megabytes: Int
        var loadMilliseconds: Double
        var jumpToEndMilliseconds: Double
        var scrollFrameMilliseconds: Percentiles
        var keystrokeMilliseconds: Percentiles
        var memorySettledMB: Double
        var memoryPeakMB: Double
    }

    static func run(megabytes: Int) -> Report {
        let text = Fixtures.rich(megabytes: megabytes)
        let controller = SourceEditorController()
        let window = host(controller)
        let load = timed {
            controller.load(text)
            window.displayIfNeeded()
        }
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
        ScrollBenchmark.pump(until: DispatchTime.now().uptimeNanoseconds + 3_000_000_000)
        return Report(
            megabytes: megabytes,
            loadMilliseconds: Percentiles.round(load),
            jumpToEndMilliseconds: Percentiles.round(jump),
            scrollFrameMilliseconds: Percentiles(scrolling),
            keystrokeMilliseconds: Percentiles(keystrokes),
            memorySettledMB: ScrollBenchmark.memoryFootprint(),
            memoryPeakMB: ScrollBenchmark.memoryFootprint(peak: true)
        )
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

    /// Times `work` through Core Animation's commit, so drawing counts.
    private static func timed(_ work: () -> Void) -> Double {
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
