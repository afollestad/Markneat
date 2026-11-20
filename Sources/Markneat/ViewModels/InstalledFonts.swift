import AppKit
import MarkneatKit
import Observation

/// The font families this Mac has, read again whenever fonts are installed or removed (Font Book, an app's installer):
/// Settings' font pickers list them, and a view that builds an `EditorTheme` from settings builds it again, so a window
/// shows a family installed while it's open (`WorkspaceWindowModel.editorTheme(accent:)`).
@MainActor
@Observable
final class InstalledFonts {
    /// Counts the changes to the installed fonts since launch.
    private(set) var generation = 0
    /// Read as a picker first lists them, and again after each change: finding the fixed-pitch families makes a font
    /// for each face installed.
    @ObservationIgnored private var listed: Families?
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init(center: NotificationCenter = .default) {
        self.center = center
        observer = center.addObserver(forName: NSFont.fontSetChangedNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fontsChanged()
            }
        }
    }

    isolated deinit {
        if let observer {
            center.removeObserver(observer)
        }
    }

    /// The system's, New York, and every installed family, with `current` when it isn't installed (chosen on another Mac).
    func choices(including current: FontChoice) -> [FontChoice] {
        Self.including(current, in: [.system, .newYork] + families.text.map(FontChoice.family))
    }

    func codeChoices(including current: FontChoice) -> [FontChoice] {
        Self.including(current, in: [.system] + families.monospaced.map(FontChoice.family))
    }

    func title(for choice: FontChoice, isCode: Bool = false) -> String {
        switch choice {
        case .system:
            isCode ? "SF Mono" : "System"
        case .newYork:
            "New York"
        case .family(let name):
            families.installed.contains(name) ? name : "\(name) (Not Installed)"
        }
    }

    private func fontsChanged() {
        listed = nil
        generation += 1
    }

    /// Read through `generation`, so a view listing them shows them again after a change.
    private var families: Families {
        _ = generation
        if let listed {
            return listed
        }
        let families = Families()
        listed = families
        return families
    }

    private static func including(_ current: FontChoice, in choices: [FontChoice]) -> [FontChoice] {
        choices.contains(current) ? choices : choices + [current]
    }
}

/// The installed families, as one reading found them.
@MainActor
private struct Families {
    /// Every family for text, without the system's hidden ones.
    let text: [String]
    /// `text`, for telling every option's title apart from a missing family's without a scan per option.
    let installed: Set<String>
    let monospaced: [String]

    init() {
        text = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted()
        installed = Set(text)
        monospaced = Array(Set((NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []).compactMap { name in
            NSFont(name: name, size: 12)?.familyName
        })).filter { !$0.hasPrefix(".") }.sorted()
    }
}
