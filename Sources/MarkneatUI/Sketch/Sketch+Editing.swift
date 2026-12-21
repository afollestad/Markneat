import CoreGraphics
import Foundation
import MarkneatKit
import PencilKit

nonisolated extension Sketch {
    /// How near the canvas's bottom ink comes before the canvas grows, so drawing never runs off it.
    package static let growthZone: CGFloat = 64
    /// How far below the ink it then reaches: far enough that it doesn't grow at every point.
    package static let growth: CGFloat = 160

    /// The canvas grown, if ink as low as `bottom` came near its bottom.
    package mutating func grow(reaching bottom: CGFloat) {
        guard bottom > canvasSize.height - Self.growthZone else {
            return
        }
        canvasSize.height = min((bottom + Self.growth).rounded(.up), SketchChunk.maxCanvasSide)
    }

    /// The canvas `height` tall, but never cutting off ink (`minimumHeight`).
    package mutating func resize(toHeight height: CGFloat) {
        canvasSize.height = min(max(height.rounded(), minimumHeight), SketchChunk.maxCanvasSide)
    }
}

/// How hard a pointer presses, as a point of a stroke takes it.
nonisolated package enum SketchPressure: Equatable, Sendable {
    /// A mouse, which can't tell.
    case none
    /// A tablet or a Sidecar Apple Pencil, from 0 to 1, about half for an ordinary stroke.
    case tablet(CGFloat)
    /// A Force Touch trackpad past its click, from 0 to 1: drawing at all already presses it.
    case trackpad(CGFloat)

    /// How much wider than the tool's width a point is drawn.
    package var widthScale: CGFloat {
        switch self {
        case .none:
            1
        case .tablet(let pressure):
            0.25 + 1.5 * min(max(pressure, 0), 1)
        case .trackpad(let pressure):
            1 + 1.5 * min(max(pressure, 0), 1)
        }
    }

    /// The force a point records, which pencil ink shades by.
    package var force: CGFloat {
        switch self {
        case .none:
            1
        case .tablet(let pressure):
            min(max(pressure, 0), 1)
        case .trackpad(let pressure):
            0.5 + 0.5 * min(max(pressure, 0), 1)
        }
    }
}

/// A stroke as a pointer draws it, point by point.
nonisolated package struct SketchStrokeBuilder {
    package let ink: PKInk
    package let width: CGFloat
    private let start: TimeInterval
    private var points: [PKStrokePoint] = []

    package init(ink: PKInk, width: CGFloat, start: TimeInterval) {
        self.ink = ink
        self.width = width
        self.start = start
    }

    package mutating func add(_ location: CGPoint, at time: TimeInterval, pressure: SketchPressure) {
        let side = width * pressure.widthScale
        points.append(PKStrokePoint(
            location: location, timeOffset: max(time - start, 0), size: CGSize(width: side, height: side), opacity: 1,
            force: pressure.force, azimuth: 0, altitude: .pi / 2
        ))
    }

    /// The stroke so far; a click alone draws a dot, which PencilKit draws only from two points.
    package var stroke: PKStroke? {
        guard let first = points.first else {
            return nil
        }
        let path = points.count == 1 ? [first, first] : points
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: path, creationDate: Date()))
    }
}

nonisolated extension PKDrawing {
    /// This drawing with what an eraser `width` wide, moved from `start` to `end`, touches taken out: the ink under it
    /// from macOS and iOS 27, whole strokes before.
    package func erasing(from start: CGPoint, to end: CGPoint, width: CGFloat) -> PKDrawing {
        guard #available(macOS 27, iOS 27, *) else {
            return erasingStrokes(from: start, to: end, width: width)
        }
        let size = CGSize(width: width, height: width)
        let points = [start, end].enumerated().map { index, location in
            PKStrokePoint(
                location: location, timeOffset: TimeInterval(index), size: size, opacity: 1, force: 1, azimuth: 0,
                altitude: .pi / 2
            )
        }
        let erased = erasingPath(PKStrokePath(controlPoints: points, creationDate: Date()))
        // Untouched, the same drawing: `erasingPath` gives a new one, which a sketch reopened and left would save as an edit.
        let cut = erased.strokes.count != strokes.count || zip(erased.strokes, strokes).contains { erased, stroke in
            erased.renderBounds != stroke.renderBounds || erased.maskedPathRanges != stroke.maskedPathRanges
                || erased.mask?.cgPath != stroke.mask?.cgPath
        }
        return cut ? erased : self
    }

    /// The strokes an eraser `width` wide, moved from `start` to `end`, touches taken out whole.
    package func erasingStrokes(from start: CGPoint, to end: CGPoint, width: CGFloat) -> PKDrawing {
        let radius = width / 2
        let swept = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            .insetBy(dx: -radius, dy: -radius)
        let kept = strokes.filter { stroke in
            guard stroke.renderBounds.intersects(swept) else {
                return true
            }
            return !stroke.path.interpolatedPoints(by: .distance(1)).contains { point in
                Self.distance(from: point.location.applying(stroke.transform), toSegment: start, end) <= radius + point.size.width / 2
            }
        }
        return kept.count == strokes.count ? self : PKDrawing(strokes: kept)
    }

    private static func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let across = end.x - start.x
        let down = end.y - start.y
        let length = across * across + down * down
        let along = length == 0 ? 0 : min(max(((point.x - start.x) * across + (point.y - start.y) * down) / length, 0), 1)
        return hypot(point.x - (start.x + along * across), point.y - (start.y + along * down))
    }
}
