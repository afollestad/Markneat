import Foundation

/// The styles tags and their `style` attributes give text.
extension HTMLBlockBuilder {
    /// The style an inline element stands for.
    static func inlineStyle(of tag: HTMLTag) -> InlineStyle? {
        switch tag.name {
        case "a":
            guard let href = tag.value(of: "href"), !href.isEmpty else {
                return nil
            }
            return .link(LinkSpec(destination: href, title: tag.value(of: "title")))
        case "b", "strong":
            // Google Docs wraps every copy in a `<b>` styled not to be bold.
            if let weight = tag.value(of: "style").map(declarations)?["font-weight"], !isBold(weight) {
                return nil
            }
            return .strong(.asterisk)
        case "i", "em":
            return .emphasis(.asterisk)
        case "u", "ins":
            return .underline(tag: "u")
        case "s", "strike", "del":
            return .strikethrough(.tilde(count: 2))
        case "code", "kbd", "samp", "tt":
            return .code(backticks: 1)
        default:
            return nil
        }
    }

    /// The styles a `style` attribute adds to an element that doesn't already mean them: bold, italic, underline,
    /// strikethrough.
    func styleEffects(of tag: HTMLTag, declarations: [String: String]) -> [Effect] {
        var effects: [Effect] = []
        let name = tag.name
        let isHeading = name.count == 2 && name.first == "h" && name.last?.isNumber == true
        if let weight = declarations["font-weight"], Self.isBold(weight), !["b", "strong", "th"].contains(name), !isHeading {
            effects.append(.style(.strong(.asterisk), start: inline.length))
        }
        if let style = declarations["font-style"], style.hasPrefix("italic") || style.hasPrefix("oblique"), name != "i", name != "em" {
            effects.append(.style(.emphasis(.asterisk), start: inline.length))
        }
        let decoration = (declarations["text-decoration"] ?? "") + " " + (declarations["text-decoration-line"] ?? "")
        // Google Docs underlines the text in each link, which already shows as one.
        if decoration.contains("underline"), !["u", "ins", "a"].contains(name),
           !elements.contains(where: { $0.effects.contains { $0.style?.isLink == true } }) {
            effects.append(.style(.underline(tag: "u"), start: inline.length))
        }
        if decoration.contains("line-through"), !["s", "del", "strike"].contains(name) {
            effects.append(.style(.strikethrough(.tilde(count: 2)), start: inline.length))
        }
        return effects
    }

    private static func isBold(_ weight: String) -> Bool {
        weight.hasPrefix("bold") || (Int(weight).map { $0 >= 600 } ?? false)
    }

    /// A `style` attribute's declarations, by lowercased property.
    static func declarations(_ style: String) -> [String: String] {
        var result: [String: String] = [:]
        for declaration in style.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else {
                continue
            }
            let property = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            result[property] = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
        }
        return result
    }
}
