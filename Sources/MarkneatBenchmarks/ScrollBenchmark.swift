import AppKit
@_spi(Benchmarks) import MarkneatEditor
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit

/// Drives the rendered view through scroll scenarios in an off-screen window, one paced frame at a time, timing each
/// frame's main-thread work (tiling, measuring, drawing) and checking its layout against the frame before.
@MainActor
final class ScrollBenchmark {
    /// One 120 Hz refresh, in seconds: the pace frames run at, and the budget a frame's work should fit.
    static let frameInterval = 1.0 / 120
    static let viewport = NSSize(width: 900, height: 1_000)

    let list: BlockListView
    let window: NSWindow
    let recorder: FrameRecorder?
    /// The shown document's leaves, which jumps aim at.
    private(set) var leafCount = 0
    private var previousLayout: BlockListLayout?
    private var samples: [Double] = []
    private var mounts: [Int] = []
    private var layouts: [Int] = []
    private var settles: [Double] = []
    private var artifacts = ArtifactCounts()
    private var anchorJumps: [AnchorJump] = []
    private var comparedFrames = 0

    init(recorder: FrameRecorder?) {
        list = BlockListView(theme: EditorTheme(textSize: 15, accent: .systemRed))
        list.engine.setImageSource(directory: try? Figures.folder(), allowsRemote: false)
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: Self.viewport),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        window.orderFrontRegardless()
        // Drawn once empty, so the window's own buffers count before any document does.
        window.displayIfNeeded()
        self.recorder = recorder
    }

    /// Opens the Markdown file at `url` as the app does, timing each stage in milliseconds: reading and decoding it,
    /// parsing it (just its start, for a large file), and drawing its first frame; then, for a large file, parsing the
    /// rest and showing the whole.
    func open(_ url: URL) -> OpenTimes {
        var start = DispatchTime.now()
        let file: LoadedMarkdownFile
        do {
            file = try MarkdownFileStore.read(url)
        } catch {
            fatalError("The fixture's file couldn't be read: \(error)")
        }
        let read = Self.milliseconds(since: start)
        start = DispatchTime.now()
        guard let preview = MarkdownParser.preview(of: file.source) else {
            let document = MarkdownParser.parse(file.source)
            let parse = Self.milliseconds(since: start)
            return OpenTimes(document: document, read: read, parse: parse, firstPaint: load(document))
        }
        let parse = Self.milliseconds(since: start)
        let firstPaint = load(preview.document, wholeFileBytes: preview.fileBytes)
        start = DispatchTime.now()
        let document = MarkdownParser.parse(file.source, continuing: preview)
        let restParse = Self.milliseconds(since: start)
        var times = OpenTimes(document: document, read: read, parse: parse, firstPaint: firstPaint)
        times.restParse = restParse
        times.restShown = load(document)
        return times
    }

    /// How long writing `document` out takes after one character is typed into a block halfway down (`serializeTime`).
    static func serializeAfterEdit(_ document: MarkdownDocument) -> Double {
        var edited = document
        let middle = edited.leaves.count / 2
        // The first block from the middle on that takes text: a divider or an image doesn't. Unedited, the document would
        // write its bytes as they were, at no cost.
        guard (middle..<min(middle + 100, edited.leaves.count)).contains(where: { edited.replaceText(in: 0..<0, ofLeaf: $0, with: "x") }) else {
            fatalError("No block near the middle took the edit")
        }
        return serializeTime(edited)
    }

    /// How long writing `document` out takes, re-checking what's written as a save does: the median of five.
    static func serializeTime(_ document: MarkdownDocument) -> Double {
        let samples = (0..<5).map { _ in
            let start = DispatchTime.now()
            _ = MarkdownSerializer.serialize(document)
            return milliseconds(since: start)
        }
        return samples.sorted()[2]
    }

    /// Shows `document` (a preview of a file's start, given `wholeFileBytes`) and returns how long until its first frame was
    /// drawn, in milliseconds.
    func load(_ document: MarkdownDocument, wholeFileBytes: Int? = nil) -> Double {
        let start = DispatchTime.now()
        leafCount = document.leaves.count
        list.setDocument(document, wholeFileBytes: wholeFileBytes)
        window.displayIfNeeded()
        // Committed, as a frame is: until then nothing has reached the screen.
        CATransaction.flush()
        let elapsed = Self.milliseconds(since: start)
        previousLayout = list.layoutSnapshot()
        return elapsed
    }

    /// Forgets the frames so far, so a scenario's setup (a jump to where it starts) doesn't count as its work.
    func startMeasuring() {
        startTiming()
        artifacts = ArtifactCounts()
        anchorJumps = []
        comparedFrames = 0
    }

    /// Forgets the frames' times and work so far, but not their layout checks: a setup frame drawn wrong is still wrong.
    func startTiming() {
        samples = []
        mounts = []
        layouts = []
        settles = []
    }

    /// Runs one scenario's frames through `body`, which calls `frame(_:)` for each.
    func scenario(_ name: String, _ body: () -> Void) -> ScenarioReport {
        startMeasuring()
        recorder?.begin(name)
        body()
        recorder?.end()
        return ScenarioReport(
            name: name,
            frames: samples.count,
            frameMilliseconds: Percentiles(samples),
            hitchesOver8ms: samples.filter { $0 > Self.frameInterval * 1_000 }.count,
            hitchesOver16ms: samples.filter { $0 > Self.frameInterval * 2_000 }.count,
            mountsPerFrame: Summary(mounts),
            layoutsPerFrame: Summary(layouts),
            settleMilliseconds: settles.isEmpty ? nil : Percentiles(settles),
            comparedFrames: comparedFrames,
            artifacts: artifacts,
            jumps: anchorJumps.isEmpty ? nil : anchorJumps
        )
    }

    /// One frame: `change` (a scroll, resize, or theme change), then layout and drawing, timed through Core Animation's
    /// commit so the text views' drawing counts; then the layout checked, and the run loop run out the rest of the frame
    /// so off-main measurements land as they would in the app.
    func frame(_ motion: FrameMotion, _ change: () -> Void) {
        let before = list.statistics
        let start = DispatchTime.now()
        // A pool per frame, as the app gets one per event; without it, every frame's autoreleased objects pile up.
        autoreleasepool {
            change()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        samples.append(Self.milliseconds(since: start))
        let after = list.statistics
        mounts.append(after.mounts - before.mounts)
        layouts.append(after.layouts - before.layouts)
        let layout = list.layoutSnapshot()
        let checked = LayoutArtifacts.check(layout, after: previousLayout, motion: motion)
        artifacts += checked.counts
        anchorJumps += checked.jumps.map { jump in
            var jump = jump
            jump.frame = samples.count
            return jump
        }
        comparedFrames += checked.compared ? 1 : 0
        previousLayout = layout
        recorder?.capture(list)
        Self.pump(until: start.uptimeNanoseconds + UInt64(Self.frameInterval * 1e9))
    }

    /// Waits, running frames' worth of run loop, until off-main measurement goes idle, and records how long that took.
    func settle(from start: DispatchTime) {
        let deadline = start.uptimeNanoseconds + 2_000_000_000
        while list.statistics.prefetching, DispatchTime.now().uptimeNanoseconds < deadline {
            Self.pump(until: DispatchTime.now().uptimeNanoseconds + UInt64(Self.frameInterval * 1e9))
            frame(.scrolled(0)) {}
        }
        settles.append(Self.milliseconds(since: start))
    }

    func scroll(to position: CGFloat) {
        let limit = max(list.documentView.map { $0.frame.height - list.contentView.bounds.height } ?? 0, 0)
        list.contentView.scroll(to: NSPoint(x: 0, y: min(max(position, 0), limit)))
        list.reflectScrolledClipView(list.contentView)
    }

    var top: CGFloat { list.contentView.bounds.minY }
    var documentHeight: CGFloat { list.documentView?.frame.height ?? 0 }

    static func pump(until deadline: UInt64) {
        while DispatchTime.now().uptimeNanoseconds < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
    }

    static func milliseconds(since start: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    }

    /// What the process has allocated and not freed, in MB: its footprint less the memory it freed that the allocator
    /// hasn't handed back to the system yet, which the footprint counts until it does, at a pace of its own.
    static func liveHeap() -> Double {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Percentiles.round(Double(statistics.size_in_use) / 1_048_576)
    }

    /// The process's memory footprint, as Activity Monitor reports it, or its highest so far, in MB.
    static func memoryFootprint(peak: Bool = false) -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let bytes = peak ? info.ledger_phys_footprint_peak : Int64(info.phys_footprint)
        return result == KERN_SUCCESS ? Percentiles.round(Double(bytes) / 1_048_576) : 0
    }
}

/// How opening a file went, in milliseconds (`ScrollBenchmark.open(_:)`).
struct OpenTimes {
    let document: MarkdownDocument
    let read: Double
    /// The whole file's parse, or only its start's, for a large file that shows its start first.
    let parse: Double
    let firstPaint: Double
    /// For a file that showed its start first: parsing the rest, then showing the whole, which happens on the main actor.
    var restParse: Double?
    var restShown: Double?
}
