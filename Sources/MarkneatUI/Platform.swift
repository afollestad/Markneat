// The target's one platform switch: the window, keyboard, colors, styles, and words the shared code reaches, under one set of names.
import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import PencilKit
import SwiftUI

/// The words for what each platform names its own way: the Mac's Finder and Trash, iOS's Files and Recently Deleted.
package enum PlatformWords {
    #if os(macOS)
    static let device = "Mac"
    static let trashWords = TrashWords.trash
    static let revealAction = "Reveal in Finder"
    /// Where a deleted workspace can come back from, as in “Move it to the Trash here too, \(…)”.
    static let putBackHint = "where Finder can put it back"
    static let passcode = "Mac password"
    static let passcodeAction = "Mac Password"
    /// After “Markneat is trying to”.
    static let unlockReason = "open your locked notes"
    static let replacePasswordReason = "replace your notes password"
    static let locksNotes = "Counted from when you last used Markneat. “Immediately” locks them when you switch to another app, or after 5 "
        + "minutes unused. They also lock when your Mac sleeps or its screen locks, and when you quit."
    static let notesTimeouts = NotesTimeout.allCases
    static let zoomHint: String? = "⌘+ and ⌘− change it too, and ⌘0 puts it back."
    static let showsAppFolders = true
    static let opensICloudSettings = true
    package static let checksGrammar = true
    static let sharesPrint = false
    static let pointsQuestions = false
    static let unreadableFolder = "Markneat may need permission to open it. Check Privacy & Security in System Settings."
    static let workspaceWindows: String? = "Each opens in a window of its own."
    static let syncedSettings = "Appearance, spelling, and Show All Files. Text size, column width, and update checks stay "
        + "with each device."

    #else
    static let device = UIDevice.current.model
    static let trashWords = TrashWords.recentlyDeleted
    static let revealAction = "Show in Files"
    static let passcode = UIDevice.current.model + " passcode"
    static let passcodeAction = UIDevice.current.model + " Passcode"
    static let unlockReason = "Open your locked notes."
    static let replacePasswordReason = "Replace your notes password."
    static let locksNotes = "Counted from when you last used Markneat. They also lock as soon as you leave it."
    static let notesTimeouts = NotesTimeout.whereLeavingLocks
    static let putBackHint = "where you can restore it"
    /// No keyboard is sure to be there to change it.
    static let zoomHint: String? = nil
    /// Files can't show the app's container, where iCloud workspaces and the backup live.
    static let showsAppFolders = false
    /// iOS opens no settings but the app's own, which hold nothing of iCloud's.
    static let opensICloudSettings = false
    /// UIKit's text views check spelling only.
    package static let checksGrammar = false
    /// Print… among the share sheet's actions, in place of the system's, which prints the Markdown: an iPhone has no
    /// menu bar.
    static let sharesPrint = true
    /// A dialog is a popover pointing at the view it's on; the Mac's belongs to its window.
    static let pointsQuestions = true
    static let unreadableFolder = "Markneat may no longer have permission to open it, or Files can't reach where it's stored."
    /// An iOS workspace can open in place of the one shown.
    static let workspaceWindows: String? = nil
    static let syncedSettings = "Appearance and spelling. Text size and column width stay with each device."

    #endif

    static var trash: String { trashWords.trash }
    static var trashAction: String { trashWords.action }

    static func trashFailure(_ name: String) -> String {
        trashWords.failure(name)
    }
}

enum PlatformMetrics {
    #if os(macOS)
    static let popoverInset: CGFloat = 12
    /// The `arrowEdge` that opens a popover above its button.
    static let popoverAboveEdge = Edge.top
    /// As wide as a folder symbol at the largest sidebar size's text.
    static let sidebarIconWidth: CGFloat = 20
    #else
    /// Clear of a glass popover's wider corners.
    static let popoverInset: CGFloat = 20
    /// UIKit reads `arrowEdge` as the popover's own edge, not its button's.
    static let popoverAboveEdge = Edge.bottom
    /// As wide as a folder symbol at the list's body text.
    static let sidebarIconWidth: CGFloat = 24
    #endif
}

nonisolated package enum PlatformSketches {
    /// `drawing`'s pixels over `rect` at `scale`, its ink as chosen: PencilKit lightens dark ink to match a dark appearance.
    package static func image(of drawing: PKDrawing, in rect: CGRect, scale: CGFloat) -> CGImage? {
        #if os(macOS)
        var image: CGImage?
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            let rendered = drawing.image(from: rect, scale: scale)
            var proposed = CGRect(origin: .zero, size: CGSize(width: rect.width * scale, height: rect.height * scale))
            image = rendered.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
        }
        return image
        #else
        var image: CGImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = drawing.image(from: rect, scale: scale).cgImage
        }
        return image
        #endif
    }
}

enum PlatformColors {
    #if os(macOS)
    /// Markneat's crimson, which the bundle names through `NSAccentColorName`, unless the person chose another in System
    /// Settings, which then wins.
    static var accent: PlatformColor { .controlAccentColor }
    #else
    /// Markneat's crimson: `tintColor` resolves to the system blue without a view, and SwiftUI draws it pale.
    static var accent: PlatformColor { UIColor(named: "AccentColor") ?? .tintColor }
    #endif
}

#if os(macOS)
package typealias PlatformWindow = NSWindow
package typealias PlatformResponder = NSResponder

extension PlatformWindow {
    /// What holds the keyboard: a text field rather than the window's field editor it holds it through, which another
    /// field (Quick Open's) takes over.
    var keyboardHolder: PlatformResponder? {
        (firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? firstResponder
    }

    package var keyboardIsFree: Bool {
        firstResponder == nil || firstResponder === self
    }

    package var keyboardTakesTyping: Bool {
        !keyboardIsFree
    }

    /// The selection of the text field holding the keyboard, which it loses as it takes the keyboard back: it selects
    /// all its text then, where the next key would replace it.
    var keyboardFieldSelection: NSRange? {
        (firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.selectedRange() : nil }
    }

    /// Main, not key: a sheet up on the window is key, and is never main.
    var isFront: Bool {
        isMainWindow
    }

    var showsSheet: Bool {
        attachedSheet != nil
    }

    /// Whether the person is in this window, a sheet over it included.
    var isInSight: Bool {
        isMainWindow
    }

    package func dropKeyboard() {
        makeFirstResponder(nil)
    }

    /// Gives `view` the keyboard, if it's shown in this window, and a text field `fieldSelection` back.
    func giveKeyboard(to view: PlatformView, fieldSelection: NSRange?) -> Bool {
        guard view.window === self, !view.isHiddenOrHasHiddenAncestor, makeFirstResponder(view) else {
            return false
        }
        if let fieldSelection, let editor = (view as? NSTextField)?.currentEditor() {
            editor.selectedRange = fieldSelection.clamped(to: (editor.string as NSString).length)
        }
        return true
    }

    package func bringForward() {
        makeKeyAndOrderFront(nil)
    }

    /// Calls `moved` each time the keyboard moves, for as long as the token returned is kept.
    func observeKeyboard(_ moved: @escaping @MainActor () -> Void) -> AnyObject {
        observe(\.firstResponder) { _, _ in
            Task { @MainActor in
                moved()
            }
        }
    }
}

extension View {
    func checkboxToggleStyle() -> some View {
        toggleStyle(.checkbox)
    }

    /// Tells `changed` where the view is, in front while its window, or a sheet over it, has the keyboard: at first, its
    /// second value then `true`, and at each change or departure.
    func onPlaceChange(
        in window: PlatformWindow?, isHidden: Bool, departures: Int, _ changed: @escaping (NotesUnlockModel.Place, Bool) -> Void
    ) -> some View {
        modifier(PlaceChange(window: window, isHidden: isHidden, departures: departures, changed: changed))
    }

    /// The pointer's hover shows `.help` already.
    func helpOnTap(_ text: String) -> some View {
        self
    }

    func borderlessMenuStyle() -> some View {
        menuStyle(.borderlessButton)
    }

    func fittedSheet(width: CGFloat = 360) -> some View {
        frame(width: width)
    }

    /// No keyboard covers a Mac window.
    func hiddenWhileTyping(_ typing: Bool) -> some View {
        self
    }

    func runsUnderKeyboard() -> some View {
        self
    }
}

private struct PlaceChange: ViewModifier {
    /// Weak: the window holds this view.
    weak var window: NSWindow?
    let isHidden: Bool
    let departures: Int
    let changed: (NotesUnlockModel.Place, Bool) -> Void
    @Environment(\.controlActiveState) private var activeState
    @State private var isInSight: Bool

    init(window: NSWindow?, isHidden: Bool, departures: Int, changed: @escaping (NotesUnlockModel.Place, Bool) -> Void) {
        self.window = window
        self.isHidden = isHidden
        self.departures = departures
        self.changed = changed
        _isInSight = State(initialValue: window?.isInSight == true)
    }

    func body(content: Content) -> some View {
        content.onFirstAndEachChange(of: isHidden ? .away : isInFront ? .inFront : .behind, departures: departures, changed)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { _ in checkSight() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignMainNotification)) { _ in checkSight() }
    }

    /// Under a sheet, `activeState` is inactive even while the person is in it.
    private var isInFront: Bool {
        activeState == .key || isInSight && window?.showsSheet == true
    }

    private func checkSight() {
        isInSight = window?.isInSight == true
    }
}
#else
package typealias PlatformWindow = UIWindow
package typealias PlatformResponder = UIResponder

extension PlatformWindow {
    var keyboardHolder: PlatformResponder? {
        Self.firstResponder(in: self)
    }

    package var keyboardIsFree: Bool {
        keyboardHolder == nil
    }

    /// Whether what holds the keyboard takes typing: a read-only text view, or rendered note, holds it only to select in,
    /// with none shown.
    package var keyboardTakesTyping: Bool {
        keyboardHolder.map { ($0 as? any UITextInput)?.isEditable ?? true } ?? false
    }

    var keyboardFieldSelection: NSRange? {
        guard let field = keyboardHolder as? UITextField, let range = field.selectedTextRange else {
            return nil
        }
        let start = field.offset(from: field.beginningOfDocument, to: range.start)
        return NSRange(location: start, length: field.offset(from: range.start, to: range.end))
    }

    var isFront: Bool {
        isKeyWindow
    }

    var showsSheet: Bool {
        rootViewController?.presentedViewController != nil
    }

    var isInSight: Bool {
        windowScene?.activationState == .foregroundActive
    }

    package func dropKeyboard() {
        endEditing(true)
    }

    func giveKeyboard(to view: PlatformView, fieldSelection: NSRange?) -> Bool {
        guard view.window === self, !sequence(first: view, next: \.superview).contains(where: \.isHidden), view.becomeFirstResponder() else {
            return false
        }
        if let fieldSelection, let field = view as? UITextField {
            let range = fieldSelection.clamped(to: field.offset(from: field.beginningOfDocument, to: field.endOfDocument))
            if let start = field.position(from: field.beginningOfDocument, offset: range.location),
               let end = field.position(from: start, offset: range.length) {
                field.selectedTextRange = field.textRange(from: start, to: end)
            }
        }
        return true
    }

    package func bringForward() {
        guard let windowScene else {
            return
        }
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(session: windowScene.session))
    }

    /// Closes the window's scene, as the Mac closes a window. An iPhone's one scene stays: the router shows the next
    /// workspace in it, in place of the one closing.
    package func close() {
        guard UIApplication.shared.supportsMultipleScenes, let windowScene else {
            return
        }
        UIApplication.shared.requestSceneSessionDestruction(windowScene.session, options: nil)
    }

    /// Posted by a view that takes or leaves the keyboard without a text view's or field's editing notices.
    package static let keyboardDidMoveNotification = Notification.Name("MarkneatKeyboardDidMove")

    /// Follows text views' and fields' editing notices, and `keyboardDidMoveNotification`: UIKit posts none for the first
    /// responder itself changing.
    func observeKeyboard(_ moved: @escaping @MainActor () -> Void) -> AnyObject {
        KeyboardObservation(moved)
    }

    private static func firstResponder(in view: UIView) -> UIResponder? {
        if view.isFirstResponder {
            return view
        }
        // Not a lazy `compactMap`'s `first`, which searches each view that has it twice, at every level.
        for subview in view.subviews {
            if let responder = firstResponder(in: subview) {
                return responder
            }
        }
        return nil
    }
}

private final class KeyboardObservation {
    private var tokens: [any NSObjectProtocol] = []

    init(_ moved: @escaping @MainActor () -> Void) {
        let names: [Notification.Name] = [
            UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification,
            UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification,
            PlatformWindow.keyboardDidMoveNotification
        ]
        tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    moved()
                }
            }
        }
    }

    isolated deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
    }
}

// The Mac's names for what the shared views read that UIKit names otherwise, or lacks.
extension PlatformColor {
    nonisolated static var alternateSelectedControlTextColor: UIColor { .white }
}

extension View {
    /// iOS has no checkbox.
    func checkboxToggleStyle() -> some View {
        toggleStyle(.switch)
    }

    /// A menu's label is already borderless.
    func borderlessMenuStyle() -> some View {
        self
    }

    /// Tells `changed` where the view is, in front while its scene is active: at first, its second value then `true`, and
    /// at each change or departure.
    func onPlaceChange(
        in window: PlatformWindow?, isHidden: Bool, departures: Int, _ changed: @escaping (NotesUnlockModel.Place, Bool) -> Void
    ) -> some View {
        modifier(PlaceChange(isHidden: isHidden, departures: departures, changed: changed))
    }

    /// `text` in a popover on tap, since a touch screen has no hover to show `.help`.
    func helpOnTap(_ text: String) -> some View {
        modifier(HelpOnTap(text: text))
    }

    /// A sheet as tall as its content: an iPhone otherwise shows a short form floating mid-screen in a full-height one.
    func fittedSheet(width _: CGFloat = 360) -> some View {
        modifier(FittedSheet())
    }

    /// Gone while `typing`, under the keyboard the pane runs beneath (`runsUnderKeyboard()`).
    @ViewBuilder
    func hiddenWhileTyping(_ typing: Bool) -> some View {
        if !typing {
            self
        }
    }

    /// Under the keyboard, whose room the editors inset themselves (`KeyboardInset`): SwiftUI's own avoidance gives it
    /// back most of a second after the keyboard bar leaves, then jumps.
    func runsUnderKeyboard() -> some View {
        ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private struct PlaceChange: ViewModifier {
    let isHidden: Bool
    let departures: Int
    let changed: (NotesUnlockModel.Place, Bool) -> Void
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onFirstAndEachChange(of: place, departures: departures, changed)
    }

    private var place: NotesUnlockModel.Place {
        guard !isHidden else {
            return .away
        }
        // Face ID itself makes the scene inactive.
        return switch scenePhase {
        case .active: .inFront
        case .background: .away
        default: .behind
        }
    }
}

private struct FittedSheet: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        // A small iPhone's keyboard may leave less room than it takes.
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
    }
}

private struct HelpOnTap: ViewModifier {
    let text: String
    @State private var isShowing = false

    func body(content: Content) -> some View {
        content
            // A finger-sized target around a small glyph, without growing its layout.
            .padding(12)
            .contentShape(Rectangle())
            .padding(-12)
            .accessibilityAddTraits(.isButton)
            .onTapGesture { isShowing = true }
            .popover(isPresented: $isShowing) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(idealWidth: 260)
                    .padding()
                    .presentationCompactAdaptation(.popover)
            }
    }
}
#endif

extension PlatformWindow: AppWindow {}

extension NSRange {
    func clamped(to length: Int) -> NSRange {
        let location = Swift.min(self.location, length)
        return NSRange(location: location, length: Swift.min(self.length, length - location))
    }
}
