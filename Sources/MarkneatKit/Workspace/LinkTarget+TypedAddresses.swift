import Foundation

extension LinkTarget {
    /// Endings that make a name typed as a link a file's, not a domain's. A fixed list, as `UTType` knows a different one on
    /// each device. Some are domains' too (`app`, `md`, `sh`, `zip`); one hardly seen on files in notes (`ai`, `pl`, `rs`)
    /// isn't here.
    private static let fileEndings = documents.union(MarkdownFileTypes.extensions).union([
        "aac", "adoc", "aif", "apk", "app", "avi", "avif", "bak", "bash", "bat", "bib", "bin", "bmp", "cfg", "cmd", "command",
        "conf", "cpp", "cs", "css", "dart", "deb", "diff", "dll", "dmg", "docm", "dwg", "eml", "env", "eps", "epub", "exe",
        "fish", "flac", "flv", "go", "gpx", "graffle", "gz", "hpp", "htm", "html", "icns", "ico", "ics", "ini", "ipa", "ipynb",
        "iso", "jar", "java", "js", "jsonl", "jsx", "kml", "kt", "less", "lock", "lua", "mkv", "mpeg", "mpg", "msg", "msi",
        "obj", "odp", "ods", "odt", "ogg", "opml", "otf", "patch", "php", "pkg", "plist", "psd", "py", "rar", "raw", "rb",
        "rpm", "rst", "rtfd", "sass", "scss", "sh", "sketch", "sql", "srt", "stl", "svelte", "svg", "swift", "tar", "tex",
        "textbundle", "tgz", "tmp", "ts", "tsv", "tsx", "ttf", "vcf", "vtt", "vue", "wasm", "webarchive", "webloc", "webm",
        "wma", "wmv", "woff", "xhtml", "xlsm", "xml", "xz", "zip", "zsh"
    ])

    /// The destination for `typed`, an address as a person typed it: a web address without its scheme, which Markdown
    /// would read as a path, gains `https://`; anything else stays as typed. `www.…` is always one, and any other
    /// `name.tld` is unless its ending is a file's or `isBesideNote` says the note's folder holds that name.
    public static func destination(typed: String, isBesideNote: (String) -> Bool) -> String {
        let start = typed.prefix { !"/?#".contains($0) }
        let parts = start.split(separator: ":", omittingEmptySubsequences: false)
        guard let name = parts.first, parts.count == 1 || (parts.count == 2 && UInt16(parts[1]) != nil) else {
            return typed
        }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, let ending = labels.last?.lowercased(), labels.allSatisfy(isHostLabel),
              ending.count > 1, ending.allSatisfy(\.isLetter) || ending.hasPrefix("xn--") else {
            return typed
        }
        guard labels[0].lowercased() == "www" || !(fileEndings.contains(ending) || isBesideNote(String(name))) else {
            return typed
        }
        return "https://" + typed
    }

    /// `_` too, which no registered domain has but a subdomain may.
    private static func isHostLabel(_ label: Substring) -> Bool {
        !label.isEmpty && label.first != "-" && label.last != "-" && label.allSatisfy { $0.isLetter || $0.isNumber || "-_".contains($0) }
    }
}
