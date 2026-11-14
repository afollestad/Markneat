import Foundation

/// Splits HTML, as other apps put it on the pasteboard, into text and tags, loosely enough for whatever they write.
///
/// Text comes out decoded (`HTMLEntities`). Comments, declarations, and processing instructions are dropped, and so is
/// everything inside `<script>`, `<style>`, `<title>`, and `<template>`, which never shows. A `<` that starts no tag is
/// text, as a browser reads it.
struct HTMLTokenizer {
    enum Token: Equatable {
        case text(String)
        case tag(HTMLTag)
    }

    private static let hiddenElements: Set<String> = ["script", "style", "title", "template", "noscript"]

    private let html: String
    private var index: String.Index
    /// Where the tag `next()` returned last starts.
    private var tagStart: String.Index?

    init(_ html: String) {
        self.html = html
        index = html.startIndex
    }

    /// `html`'s `<img>` tags with a source, outside `<pre>`, in order, each with where it's written: the images
    /// `HTMLDisplay` shows from it, one for one (`HTMLImporter` skips those in `<pre>`).
    static func imageTags(_ html: String) -> [(range: Range<String.Index>, tag: HTMLTag)] {
        var tokenizer = HTMLTokenizer(html)
        var images: [(range: Range<String.Index>, tag: HTMLTag)] = []
        var preDepth = 0
        while let token = tokenizer.next() {
            guard case .tag(let tag) = token else {
                continue
            }
            if tag.name == "pre" {
                preDepth = max(preDepth + (tag.isClosing ? -1 : 1), 0)
            } else if tag.name == "img", !tag.isClosing, preDepth == 0, tag.value(of: "src")?.isEmpty == false,
                      let start = tokenizer.tagStart {
                images.append((start..<tokenizer.index, tag))
            }
        }
        return images
    }

    /// Every tag in `html`, in order, each with where it's written; those inside comments and hidden elements aren't.
    static func tags(_ html: String) -> [(range: Range<String.Index>, tag: HTMLTag)] {
        var tokenizer = HTMLTokenizer(html)
        var tags: [(range: Range<String.Index>, tag: HTMLTag)] = []
        while let token = tokenizer.next() {
            if case .tag(let tag) = token, let start = tokenizer.tagStart {
                tags.append((start..<tokenizer.index, tag))
            }
        }
        return tags
    }

    static func tokens(_ html: String) -> [Token] {
        var tokenizer = HTMLTokenizer(html)
        var tokens: [Token] = []
        while let token = tokenizer.next() {
            tokens.append(token)
        }
        return tokens
    }

    mutating func next() -> Token? {
        while index < html.endIndex {
            if html[index] != "<" {
                let end = html[index...].firstIndex(of: "<") ?? html.endIndex
                let text = html[index..<end]
                index = end
                return .text(HTMLEntities.decode(text))
            }
            let rest = html[index...]
            if rest.hasPrefix("<!--") {
                skip(past: "-->", from: html.index(index, offsetBy: 4))
                continue
            }
            let afterBracket = html.index(after: index)
            guard afterBracket < html.endIndex else {
                index = html.endIndex
                return .text("<")
            }
            let next = html[afterBracket]
            if next == "!" || next == "?" {
                skip(past: ">", from: afterBracket)
                continue
            }
            guard next.isLetter || (next == "/" && html.index(after: afterBracket) < html.endIndex
                && html[html.index(after: afterBracket)].isLetter), let end = tagEnd(from: afterBracket) else {
                index = afterBracket
                return .text("<")
            }
            let source = String(html[index...end])
            tagStart = index
            index = html.index(after: end)
            guard let tag = HTMLTag(source) else {
                return .text(HTMLEntities.decode(Substring(source)))
            }
            if !tag.isClosing, !tag.isSelfClosing, Self.hiddenElements.contains(tag.name) {
                skipElement(named: tag.name)
                continue
            }
            return .tag(tag)
        }
        return nil
    }

    /// The `>` closing the tag that starts before `start`, past any quoted attribute value.
    private func tagEnd(from start: String.Index) -> String.Index? {
        var quote: Character?
        var position = start
        while position < html.endIndex {
            let character = html[position]
            if let open = quote {
                if character == open {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return position
            } else if character == "<" {
                return nil
            }
            position = html.index(after: position)
        }
        return nil
    }

    private mutating func skip(past terminator: String, from start: String.Index) {
        guard start <= html.endIndex, let found = html[start...].range(of: terminator) else {
            index = html.endIndex
            return
        }
        index = found.upperBound
    }

    /// Past the end tag of a hidden element, or to the end when it's never closed.
    private mutating func skipElement(named name: String) {
        guard let found = html[index...].range(of: "</" + name, options: .caseInsensitive) else {
            index = html.endIndex
            return
        }
        skip(past: ">", from: found.upperBound)
    }
}
