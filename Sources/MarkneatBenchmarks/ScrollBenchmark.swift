import AppKit
@_spi(Benchmarks) import MarkneatEditor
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
    private var previousLayout: BlockListLayout?
    private var samples: [Double] = []
    private var mounts: [Int] = []
    private var layouts: [Int] = []
    private var settles: [Double] = []
    private var artifacts = ArtifactCounts()
    private var comparedFrames = 0

    init(recorder: FrameRecorder?) {
        list = BlockListView(theme: EditorTheme(textSize: 15, accent: .systemRed))
        list.setImageSource(directory: try? Figures.folder(), allowsRemote: false)
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: Self.viewport),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        window.orderFrontRegardless()
        self.recorder = recorder
    }

    /// Shows `document` and returns how long until its first frame was drawn, in milliseconds.
    func load(_ document: MarkdownDocument) -> Double {
        let start = DispatchTime.now()
        list.setDocument(document)
        window.displayIfNeeded()
        let elapsed = Self.milliseconds(since: start)
        previousLayout = list.layoutSnapshot()
        return elapsed
    }

    /// Forgets the frames so far, so a scenario's setup (a jump to where it starts) doesn't count as its work.
    func startMeasuring() {
        samples = []
        mounts = []
        layouts = []
        settles = []
        artifacts = ArtifactCounts()
        comparedFrames = 0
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
            artifacts: artifacts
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
        artifacts += checked.0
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
