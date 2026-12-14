import MarkneatEditorCore

/// What the share sheet offers beside macOS's own ways to share a note.
package enum SharingExtra: Hashable {
    /// Sharing with people, which the note's workspace can't do now, for the reason given.
    case unavailable(String)
    case exportPDF
    case exportHTML
    case print

    package var title: String {
        switch self {
        case .unavailable: "Share with People…"
        case .exportPDF: "Export as PDF…"
        case .exportHTML: "Export as HTML…"
        case .print: "Print…"
        }
    }

    package var symbol: String {
        switch self {
        case .unavailable: "person.2"
        case .exportPDF: "doc.richtext"
        case .exportHTML: "globe"
        case .print: "printer"
        }
    }
}

/// Where the share sheet opens: the toolbar item clicked, found under the click, as SwiftUI hands a toolbar button's
/// action no view of its own.
package struct SharingAnchor {
    package weak var view: PlatformView?
    package let rect: CGRect

    package init(view: PlatformView?, rect: CGRect) {
        self.view = view
        self.rect = rect
    }
}
