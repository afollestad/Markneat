import AppKit
import MarkneatAppCore

/// Credits are the only extra content the standard About panel accepts, so the byline, links, and licenses go there; the
/// panel still reads the name, icon, version, and copyright from Info.plist.
@MainActor
enum AboutPanel {
    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    static var credits: NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .paragraphStyle: paragraphStyle
        ]
        let credits = NSMutableAttributedString(string: "\nMade with ❤️ by Aidan Follestad\n\n", attributes: attributes)
        credits.append(link("Website", to: "https://markneat.af.codes", attributes: attributes))
        credits.append(NSAttributedString(string: " | ", attributes: attributes))
        credits.append(link("Ko-fi", to: "https://ko-fi.com/aidan1995", attributes: attributes))
        for license in SoftwareLicense.all {
            credits.append(notice(license))
        }
        return credits
    }

    private static func notice(_ license: SoftwareLicense) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.paragraphSpacing = 6
        // The panel's text view runs nearly to the window's edges; this lines the notice up with the copyright below it.
        let inset: CGFloat = 14
        paragraphStyle.firstLineHeadIndent = inset
        paragraphStyle.headIndent = inset
        paragraphStyle.tailIndent = -inset
        let notice = NSMutableAttributedString(
            string: "\n\nMarkneat includes \(license.name):\n",
            attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize), .paragraphStyle: paragraphStyle]
        )
        notice.append(NSAttributedString(
            string: license.paragraphs.joined(separator: "\n"),
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .paragraphStyle: paragraphStyle]
        ))
        return notice
    }

    private static func link(_ label: String, to urlString: String, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var attributes = attributes
        if let url = URL(string: urlString) {
            attributes[.link] = url
            attributes[.foregroundColor] = NSColor.linkColor
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return NSAttributedString(string: label, attributes: attributes)
    }
}
