import Foundation
import Testing

@testable import MarkneatKit

/// The Markdown corpus round-trip and parser tests run over: every GFM spec and extension example, real READMEs, and
/// hand-written edge cases.
enum Fixtures {
    struct Document: Sendable, CustomTestStringConvertible {
        let name: String
        let source: SourceBuffer

        var testDescription: String { name }
    }

    static let directory: URL = {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            preconditionFailure("Missing the Fixtures resource folder")
        }
        return url
    }()

    /// Real documents and edge cases, decoded the way the app decodes files (a byte order mark is removed).
    static let files: [Document] = ["documents", "edges"].flatMap { folder -> [Document] in
        let folderURL = directory.appendingPathComponent(folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
        return names.filter { $0.hasSuffix(".md") }.sorted().compactMap { name in
            guard let data = try? Data(contentsOf: folderURL.appendingPathComponent(name)),
                  let decoded = try? TextDecoder.decode(data) else {
                return nil
            }
            return Document(name: "\(folder)/\(name)", source: SourceBuffer(bytes: decoded.utf8))
        }
    }

    /// The Markdown of every example in the GFM spec and its extensions document.
    static let specExamples: [Document] = ["spec.txt", "extensions.txt"].flatMap { name -> [Document] in
        let url = directory.appendingPathComponent("gfm").appendingPathComponent(name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return examples(in: text).enumerated().map { index, markdown in
            Document(name: "\(name) example \(index + 1)", source: SourceBuffer(markdown))
        }
    }

    static var all: [Document] { files + specExamples }

    private static func examples(in spec: String) -> [String] {
        let fence = String(repeating: "`", count: 32)
        var examples: [String] = []
        var current: [Substring]?
        var inMarkdown = false
        for line in spec.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(fence + " example") {
                current = []
                inMarkdown = true
            } else if line == fence {
                current = nil
                inMarkdown = false
            } else if inMarkdown, line == "." {
                examples.append((current ?? []).map { $0 + "\n" }.joined().replacingOccurrences(of: "→", with: "\t"))
                inMarkdown = false
            } else if inMarkdown {
                current?.append(line)
            }
        }
        return examples
    }
}
