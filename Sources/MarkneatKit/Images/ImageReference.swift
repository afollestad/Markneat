import CryptoKit
import Foundation

/// Where an image's source points, read as a viewer of the document would: a path relative to the document's folder, a
/// `file:` URL or absolute path, a web address, or inline `data:`.
public enum ImageReference: Hashable, Sendable {
    case file(URL)
    /// An `http` or `https` address, which loads only once the person allows the document's remote images.
    case remote(URL)
    case data(URL)

    /// `source` as written in an image (`ImageSpec.source`), resolved against `directory`, the document's folder; `nil`
    /// for an empty source, a relative one with no folder to resolve it in, or a scheme no image comes from.
    public init?(source: String, relativeTo directory: URL?) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        if let scheme = Self.scheme(of: trimmed) {
            switch scheme {
            case "http", "https":
                guard let url = URL(string: trimmed) else {
                    return nil
                }
                self = .remote(url)
            case "file":
                guard let url = URL(string: trimmed), url.isFileURL else {
                    return nil
                }
                self = .file(url.standardizedFileURL)
            case "data":
                guard let url = URL(string: trimmed) else {
                    return nil
                }
                self = .data(url)
            default:
                return nil
            }
            return
        }
        // A source may be written percent-encoded, as URLs often are (`my%20image.png`), or not (`<my image.png>`).
        // A `#` or `?` it decodes to (`%23`) belongs to the file's name, so the query and fragment come off first.
        let encoded = Self.withoutQueryOrFragment(trimmed)
        let path = encoded.removingPercentEncoding ?? encoded
        if path.hasPrefix("/") {
            self = .file(URL(fileURLWithPath: path).standardizedFileURL)
        } else if let directory {
            self = .file(directory.appendingPathComponent(path).standardizedFileURL)
        } else {
            return nil
        }
    }

    /// The same image's identity wherever it's referenced from, for caches. An inline `data:` image's is a digest of
    /// it: the whole URL, megabytes of it, would be hashed at every lookup. Costs as much as the source once to make, so
    /// whoever asks for it often keeps it (`ImageCell.key`).
    public var key: String {
        switch self {
        case .file(let url), .remote(let url):
            url.absoluteString
        case .data(let url):
            "data:sha256," + SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    public var isRemote: Bool {
        if case .remote = self {
            return true
        }
        return false
    }

    /// A URL scheme `source` starts with (`https:`), lowercased; a path's `C:`-like start never counts, and neither does
    /// a colon after a slash (`images/a:b.png`).
    private static func scheme(of source: String) -> String? {
        guard let colon = source.firstIndex(of: ":") else {
            return nil
        }
        let candidate = source[..<colon]
        guard candidate.count > 1, let first = candidate.first, first.isASCII, first.isLetter,
              candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) else {
            return nil
        }
        return candidate.lowercased()
    }

    /// A relative path's `?query` or `#fragment` names no part of the file on disk.
    private static func withoutQueryOrFragment(_ path: String) -> String {
        guard let end = path.unicodeScalars.firstIndex(where: { $0 == "?" || $0 == "#" }) else {
            return path
        }
        return String(path[..<end])
    }
}
