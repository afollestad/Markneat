import Foundation
import MarkneatKit

/// The room a block gives an image, for decoding it no larger than it shows: its written size, the line's width, and
/// the display's pixels a point. Its side comes once the image's own size is known, which for a web image is only as
/// it loads (`ImageDecoder.decode(_:side:fit:read:)` works it out from the header then).
nonisolated package struct ImageFit: Sendable, Equatable {
    /// Its written size (`ImageSpec.width`, `height`).
    package let width: Int?
    package let height: Int?
    /// The line's width, in points.
    package let available: CGFloat
    /// Pixels a point on the display.
    package let scale: CGFloat

    /// The longest side, in pixels, to decode an image of `natural` size at for showing it here; `nil` before its size
    /// is known.
    package func side(for natural: CGSize?) -> Int? {
        guard let natural, let size = Self.size(natural: natural, width: width, height: height) else {
            return nil
        }
        return Self.side(natural: natural, shown: Self.fitted(size, to: available), scale: scale)
    }

    /// The longest side, in pixels, to decode an image of `natural` size at to draw it `shown` points large on a display
    /// of `scale`: enough along whichever way it's stretched more, a written size being free to change its shape.
    package static func side(natural: CGSize, shown: CGSize, scale: CGFloat) -> Int {
        guard natural.width > 0, natural.height > 0 else {
            return Int((max(shown.width, shown.height) * scale).rounded(.up))
        }
        let stretch = max(shown.width / natural.width, shown.height / natural.height)
        return Int((max(natural.width, natural.height) * stretch * scale).rounded(.up))
    }

    /// The size an image shows at before it's fitted to a line: its written size (one side given keeps the image's
    /// shape), or its natural one; `nil` when neither gives one.
    package static func size(natural: CGSize?, width: Int?, height: Int?) -> CGSize? {
        if let natural, natural.width > 0, natural.height > 0 {
            switch (width, height) {
            case let (width?, height?):
                return CGSize(width: width, height: height)
            case let (width?, nil):
                return CGSize(width: CGFloat(width), height: CGFloat(width) * natural.height / natural.width)
            case let (nil, height?):
                return CGSize(width: CGFloat(height) * natural.width / natural.height, height: CGFloat(height))
            case (nil, nil):
                return natural
            }
        }
        if let width, let height {
            return CGSize(width: width, height: height)
        }
        return nil
    }

    /// `size` no wider than a line `available` points wide, keeping its shape, in whole points within what an image may
    /// claim.
    package static func fitted(_ size: CGSize, to available: CGFloat) -> CGSize {
        var size = size
        if size.width > available, available > 0 {
            size = CGSize(width: available, height: size.height * available / size.width)
        }
        // A tag can claim any size; past this, sizes derived from it would overflow.
        let side = { (value: CGFloat) in min(max(value.isFinite ? value.rounded() : 1, 1), ImageReads.maxSide) }
        return CGSize(width: side(size.width), height: side(size.height))
    }
}
