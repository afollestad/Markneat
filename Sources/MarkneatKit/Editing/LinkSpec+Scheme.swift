import Foundation

extension LinkSpec {
    /// The scheme this link's destination has before the address `text` is, when that leads to the same host, whatever its
    /// case, which a browser lowers in a destination alone.
    func scheme(addedTo text: String) -> String? {
        ["https://", "http://", "mailto:"].first { scheme in
            destination.hasPrefix(scheme) && Self.host(of: destination.dropFirst(scheme.count)) == Self.host(of: text[...])
        }
    }

    private static func host(of address: Substring) -> String {
        address.prefix { !"/?#".contains($0) }.lowercased()
    }
}
