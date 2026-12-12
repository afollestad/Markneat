import CoreText
import Foundation
import MarkneatKit
import Observation

/// The font families this device has, read again whenever fonts are installed or removed (Font Book, an app's installer):
/// Settings' font pickers list them, and a view that builds an `EditorTheme` from settings builds it again, so a window
/// shows a family installed while it's open (`WorkspaceWindowModel.editorTheme(accent:)`).
@MainActor
@Observable
package final class InstalledFonts {
    /// Counts the changes to the installed fonts since launch.
    package private(set) var generation = 0
    /// Read as a picker first lists them, and again after each change: finding the fixed-pitch families reads every
    /// face installed.
    @ObservationIgnored private var listed: Families?
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    /// CoreText's notice, which carries installs in other apps (Font Book) too once this process has drawn or listed
    /// fonts. AppKit's `NSFont.fontSetChangedNotification` waits for `NSFontManager` to have listed them.
    nonisolated static let changeNotice = Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String)

    package init(center: NotificationCenter = .default) {
        self.center = center
        observer = center.addObserver(forName: Self.changeNotice, object: nil, queue: .main) { [weak self] _ in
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

    /// The system's, New York, and every installed family, with `current` when it isn't installed (chosen on another
    /// device).
    package func choices(including current: FontChoice) -> [FontChoice] {
        Self.including(current, in: [.system, .newYork] + families.text.map(FontChoice.family))
    }

    package func codeChoices(including current: FontChoice) -> [FontChoice] {
        Self.including(current, in: [.system] + families.monospaced.map(FontChoice.family))
    }

    package func title(for choice: FontChoice, isCode: Bool = false) -> String {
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
        text = ((CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        installed = Set(text)
        let faces = CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionCreateFromAvailableFonts(nil)) as? [CTFontDescriptor]
        monospaced = Set((faces ?? []).compactMap(Self.monospacedFamily)).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// The family of `face` when it's fixed-pitch, read from its descriptor without making a font of it.
    private static func monospacedFamily(_ face: CTFontDescriptor) -> String? {
        guard let traits = CTFontDescriptorCopyAttribute(face, kCTFontTraitsAttribute) as? [CFString: Any],
              let symbolic = traits[kCTFontSymbolicTrait] as? UInt32,
              symbolic & CTFontSymbolicTraits.traitMonoSpace.rawValue != 0 else {
            return nil
        }
        return CTFontDescriptorCopyAttribute(face, kCTFontFamilyNameAttribute) as? String
    }
}
