import Foundation

/// Generated Markdown to scroll: the same bytes every run, so results compare across commits.
enum Fixtures {
    /// The fixture `options` names, written to a file of its own in the temporary folder, and its size in bytes. A child
    /// process writes it, so building the fixture's text leaves nothing behind in the memory this process measures.
    static func file(for options: Options) -> (url: URL, bytes: Int) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("markneat-benchmark-\(UUID().uuidString).md")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["fixture", "--fixture", options.fixture, "--size", "\(options.megabytes)", "--output", url.path]
        do {
            try child.run()
        } catch {
            fatalError("The fixture's writer couldn't start: \(error)")
        }
        child.waitUntilExit()
        guard child.terminationStatus == 0, let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int else {
            fatalError("The fixture couldn't be written to \(url.path)")
        }
        return (url, size)
    }

    /// `fixture`'s work, in the child process: the fixture `options` names, written to the file `options.output` names.
    static func write(for options: Options) {
        do {
            try Data(markdown(for: options).utf8).write(to: URL(fileURLWithPath: options.output.path))
        } catch {
            fatalError("The fixture couldn't be written to \(options.output.path): \(error)")
        }
    }

    static func markdown(for options: Options) -> String {
        switch options.fixture {
        case "code": codeFence(megabytes: options.megabytes)
        case "paragraph": longParagraph(megabytes: options.megabytes)
        case "table": table(rows: 10_000)
        default: rich(megabytes: options.megabytes)
        }
    }

    /// A document of `megabytes` MB mixing every kind of block: front matter, headings, short and long paragraphs with
    /// inline styles, nested and task lists, multi-paragraph quotes, code, tables, images, rules, and HTML.
    static func rich(megabytes: Int) -> String {
        let target = megabytes * 1_000_000
        var generator = SplitMix(seed: 2_026)
        var output = "---\ntitle: Scroll benchmark\ntags: [fixture, generated]\n---\n\n"
        output.reserveCapacity(target + 4_096)
        var number = 0
        while output.utf8.count < target {
            output += section(number, &generator)
            number += 1
        }
        return output
    }

    /// One fenced code block `megabytes` MB long, the case that has to split into segments.
    static func codeFence(megabytes: Int) -> String {
        let target = megabytes * 1_000_000
        var output = "```swift\n"
        output.reserveCapacity(target + 64)
        var line = 0
        while output.utf8.count < target {
            output += "let value\(line) = compute(\(line), scale: \(line % 97)) // keep going\n"
            line += 1
        }
        return output + "```\n"
    }

    /// One table of `rows` rows under a paragraph, each row a block of its own in shared columns, some of whose cells
    /// wrap.
    static func table(rows: Int) -> String {
        var generator = SplitMix(seed: 14)
        var output = "Inventory, row by row.\n\n| Item | Count | Notes | Status |\n| --- | --: | --- | :-: |\n"
        output.reserveCapacity(rows * 96)
        for row in 0..<rows {
            let notes = sentence(&generator, words: 2 + generator.next(generator.next(8) == 0 ? 30 : 6))
            output += "| \(words[generator.next(words.count)]) \(row) | \(row * 7 % 1_000) | \(notes) | \(row % 3 == 0 ? "done" : "open") |\n"
        }
        return output + "\nAfter the table.\n"
    }

    /// One paragraph `megabytes` MB long, the case that shows as segments of plain text.
    static func longParagraph(megabytes: Int) -> String {
        let target = megabytes * 1_000_000
        var generator = SplitMix(seed: 7)
        var output = ""
        output.reserveCapacity(target + 4_096)
        while output.utf8.count < target {
            output += sentence(&generator, words: 40) + " "
        }
        return output + "\n"
    }

    /// One paragraph of `count` bare links, a line each.
    static func linkLines(count: Int) -> String {
        (0..<count).map { "http://host\($0).example.com/page/\($0 % 97)\n" }.joined()
    }

    static let words = [
        "garden", "river", "temple", "morning", "lantern", "harbor", "maple", "station", "quiet", "window", "bridge", "orchard",
        "the", "and", "of", "a", "to", "in", "slowly", "early", "across", "under", "between", "notes", "letters", "paper"
    ]

    static func sentence(_ generator: inout SplitMix, words count: Int) -> String {
        var parts: [String] = []
        for index in 0..<count {
            var word = words[generator.next(words.count)]
            switch generator.next(40) {
            case 0: word = "**\(word)**"
            case 1: word = "*\(word)*"
            case 2: word = "`\(word)`"
            case 3: word = "[\(word)](https://example.com/\(word))"
            case 4: word = "~~\(word)~~"
            default: break
            }
            parts.append(index == 0 ? word.capitalized : word)
        }
        return parts.joined(separator: " ") + "."
    }

    private static func section(_ number: Int, _ generator: inout SplitMix) -> String {
        var blocks = ["## Section \(number): \(sentence(&generator, words: 3).dropLast())"]
        for _ in 0..<(2 + generator.next(4)) {
            blocks.append(sentence(&generator, words: 8 + generator.next(120)))
        }
        if generator.next(3) == 0 {
            blocks.append("![A \(words[generator.next(words.count)])](images/figure-\(number % 12).png)")
        }
        let items = (0..<(2 + generator.next(4))).map { item in
            // Three spaces: past the `1. ` marker, so the bullet nests inside the item.
            let nested = generator.next(4) == 0 ? "\n   - \(sentence(&generator, words: 5))" : ""
            return generator.next(5) == 0
                ? "- [\(generator.next(2) == 0 ? "x" : " ")] \(sentence(&generator, words: 6))"
                : "\(item + 1). \(sentence(&generator, words: 4 + generator.next(20)))\(nested)"
        }
        blocks.append(items.joined(separator: "\n"))
        if generator.next(2) == 0 {
            blocks.append("> \(sentence(&generator, words: 20))\n>\n> \(sentence(&generator, words: 12))")
        }
        if generator.next(3) == 0 {
            let lines = (0..<(3 + generator.next(14))).map { "    let item\($0) = notes[\($0)].\(words[generator.next(words.count)])" }
            blocks.append("```swift\nfunc section\(number)() {\n\(lines.joined(separator: "\n"))\n}\n```")
        }
        if generator.next(5) == 0 {
            let rows = (0..<(2 + generator.next(5))).map { row in
                "| \(words[generator.next(words.count)]) | \(row * 7) | \(sentence(&generator, words: 3)) |"
            }
            blocks.append("| Name | Count | Notes |\n| --- | ---: | --- |\n\(rows.joined(separator: "\n"))")
        }
        if generator.next(8) == 0 {
            blocks.append("---")
        }
        // By number, not the generator, so the rest of the fixture stays as it was.
        if number % 7 == 3 {
            blocks.append("<p align=\"center\"><b>Section \(number)</b> ends <em>here</em>.</p>")
        }
        return blocks.joined(separator: "\n\n") + "\n\n"
    }
}

/// A small, fast, seeded generator, so every run produces the same fixture.
struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Int(value % UInt64(bound))
    }
}
