import AppKit
@_spi(Benchmarks) import MarkneatEditor

/// The scroll scenarios: the ways people move through a long document, each a few seconds of 120 Hz frames.
extension ScrollBenchmark {
    static let scenarioNames = [
        "steadyScroll", "fling", "pageDown", "jumps", "scrollBackUp", "liveResize", "panelToggles", "textSizeChanges",
        "appearanceChanges", "typing"
    ]

    /// Every scenario in order, or only the one named.
    func runAll(only name: String? = nil) -> [ScenarioReport] {
        let bodies: [String: () -> Void] = [
            "steadyScroll": steadyScroll,
            "fling": fling,
            "pageDown": pageDown,
            "jumps": jumps,
            "scrollBackUp": scrollBackUp,
            "liveResize": liveResize,
            "panelToggles": panelToggles,
            "textSizeChanges": textSizeChanges,
            "appearanceChanges": appearanceChanges,
            "typing": typing
        ]
        return Self.scenarioNames.filter { name == nil || $0 == name }.compactMap { scenarioName in
            bodies[scenarioName].map { scenario(scenarioName, $0) }
        }
    }

    /// 1,500 points a second down from the top, as a trackpad's steady scroll.
    func steadyScroll() {
        jump(to: 0)
        for _ in 0..<240 {
            scrollBy(12.5)
        }
    }

    /// A flick from a quarter of the way down: fast, then slowing as momentum does.
    func fling() {
        jump(to: documentHeight * 0.25)
        var velocity: CGFloat = 120
        for _ in 0..<180 {
            scrollBy(velocity)
            velocity *= 0.975
        }
    }

    /// Page Down every few frames.
    func pageDown() {
        jump(to: documentHeight * 0.4)
        for frameNumber in 0..<120 {
            scrollBy(frameNumber.isMultiple(of: 6) ? Self.viewport.height * 0.9 : 0)
        }
    }

    /// Jumps anywhere, as the scroller's track or an outline entry does, each waited out until measuring settles.
    func jumps() {
        var generator = SplitMix(seed: 7)
        for _ in 0..<30 {
            let start = DispatchTime.now()
            jump(to: documentHeight * CGFloat(generator.next(1_000)) / 1_000)
            settle(from: start)
        }
    }

    /// Up from a place never shown, through blocks only ever estimated: anchor correction's hardest case.
    func scrollBackUp() {
        jump(to: documentHeight * 0.83)
        for _ in 0..<240 {
            scrollBy(-20)
        }
    }

    /// Dragging the window's edge narrower and back.
    func liveResize() {
        jump(to: documentHeight * 0.55)
        for frameNumber in 0..<120 {
            let phase = abs(CGFloat(frameNumber % 120) - 60) / 60
            resize(to: 520 + (Self.viewport.width - 520) * phase)
        }
        resize(to: Self.viewport.width)
    }

    /// The sidebar (240 points) and an inspector (260) opening and closing, each a sudden width change, waited out
    /// until measuring settles.
    func panelToggles() {
        jump(to: documentHeight * 0.62)
        for width in [660.0, 900, 640, 900, 400, 660, 900, 640, 900, 400, 900] {
            let start = DispatchTime.now()
            resize(to: width)
            settle(from: start)
        }
    }

    /// Light and dark, and accent colors: everything redraws and nothing rewraps.
    func appearanceChanges() {
        jump(to: documentHeight * 0.36)
        let looks: [(NSAppearance.Name, NSColor)] = [(.darkAqua, .systemBlue), (.aqua, .systemRed), (.darkAqua, .systemGreen), (.aqua, .systemRed)]
        for (appearance, accent) in looks {
            let start = DispatchTime.now()
            frame(.relaid) {
                window.appearance = NSAppearance(named: appearance)
                list.setTheme(EditorTheme(textSize: list.theme.textSize, accent: accent))
            }
            settle(from: start)
        }
    }

    /// ⌘+ and ⌘− a few times, each waited out until measuring settles.
    func textSizeChanges() {
        jump(to: documentHeight * 0.48)
        for size in [17.0, 20, 13, 15, 24, 15] {
            let start = DispatchTime.now()
            frame(.relaid) {
                list.setTheme(EditorTheme(textSize: size, accent: list.theme.accent))
            }
            settle(from: start)
        }
    }

    /// Typing at the end of a paragraph halfway down (or of a table row's last cell, in a table), with a Return every 20
    /// keys: each frame is one keystroke's commit to the model (with an undo snapshot when it starts a run of typing, as
    /// each Return does), re-measuring, and drawing. With no block there that takes typing (the code and paragraph
    /// fixtures), it reports no frames.
    func typing() {
        jump(to: documentHeight * 0.5)
        let controller = EditorController()
        list.beginEditing(with: controller)
        let placed = list.placeCaretInVisibleParagraph()
        startMeasuring()
        guard placed else {
            return
        }
        let keys = Array("abcdefgh ")
        for key in 0..<120 {
            frame(.edited) {
                if key % 20 == 19 {
                    list.pressReturn()
                } else {
                    list.typeAtCaret(String(keys[key % keys.count]))
                }
            }
        }
        withExtendedLifetime(controller) {}
    }

    private func scrollBy(_ delta: CGFloat) {
        let target = top + delta
        let clamped = min(max(target, 0), max(documentHeight - list.contentView.bounds.height, 0))
        frame(.scrolled(clamped - top)) {
            scroll(to: clamped)
        }
    }

    private func jump(to position: CGFloat) {
        frame(.jumped) {
            scroll(to: position)
        }
    }

    private func resize(to width: CGFloat) {
        frame(.relaid) {
            window.setContentSize(NSSize(width: width.rounded(), height: Self.viewport.height))
        }
    }
}
