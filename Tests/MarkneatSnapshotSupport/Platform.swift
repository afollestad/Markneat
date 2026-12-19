// The target's one platform switch: the accent's color type.
#if os(macOS)
import AppKit

package typealias SnapshotColor = NSColor

extension SnapshotAccent {
    package static let color = NSColor(name: "MarkneatAccent") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? variants.dark : variants.light
    }
}

extension SnapshotColor {
    static func srgb(red: CGFloat, green: CGFloat, blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}
#elseif os(watchOS)
import UIKit

package typealias SnapshotColor = UIColor

extension SnapshotAccent {
    /// The watch is dark only, and lacks dynamic colors.
    package static let color = variants.dark
}

extension SnapshotColor {
    static func srgb(red: CGFloat, green: CGFloat, blue: CGFloat) -> UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1)
    }
}
#else
import UIKit

package typealias SnapshotColor = UIColor

extension SnapshotAccent {
    package static let color = UIColor { traits in
        traits.userInterfaceStyle == .dark ? variants.dark : variants.light
    }
}

extension SnapshotColor {
    static func srgb(red: CGFloat, green: CGFloat, blue: CGFloat) -> UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1)
    }
}
#endif
